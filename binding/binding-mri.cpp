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
#include "script-evaluation.h"
#include "script-archive.h"
#include "rpgmr-script-normalizer.h"
#include "exception-report.h"
#include "binding.h"

#include "sharedstate.h"
#include "eventthread.h"
#include "net/net.h"

#include <vector>
#include "util/host-errors.h"
#include "util/rapidcsv.h"

extern "C" {
#include <ruby.h>

#if RAPI_FULL >= 190
#include <ruby/encoding.h>
#endif

#if RAPI_FULL <= 187
extern VALUE rb_argv;
#endif
#if RAPI_FULL < 200
/* Linked into the classic Ruby libraries by Scripts/build_mkxp_helpers.sh;
 * there is no zlib extension file to require. */
void Init_zlib();
#endif
}

#ifdef __WIN32__
#include "binding-mri-win32.h"
#endif

#include <assert.h>
#include <array>
#include <cstdlib>
#include <cstring>
#include <sstream>
#include <stdio.h>
#include <string>
#include <exception>
#include <utility>
#include <zlib.h>

#ifdef __APPLE__
#include <CommonCrypto/CommonDigest.h>
#endif

#include <SDL_cpuinfo.h>
#include <SDL_filesystem.h>
#include <SDL_loadso.h>
#include <SDL_power.h>

extern const char module_rpg1[];
extern const char module_rpg2[];
extern const char module_rpg3[];

static VALUE topSelf;

static void mriBindingExecute();
static void mriBindingTerminate();
static void mriBindingReset();

ScriptBinding scriptBindingImpl = {mriBindingExecute, mriBindingTerminate,
    mriBindingReset};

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

#ifdef MKXPZ_MINIFFI
void MiniFFIBindingInit();
#endif

#ifdef MKXPZ_STEAM
void CUSLBindingInit();
#endif

void httpBindingInit();

RB_METHOD(mkxpDelta);
RB_METHOD(mriPrint);
RB_METHOD(mriP);
RB_METHOD(mkxpDataDirectory);
RB_METHOD(mkxpSetTitle);
RB_METHOD(mkxpGetTitle);
RB_METHOD(mkxpDesensitize);
RB_METHOD(mkxpPuts);
RB_METHOD(mkxpTelemetry);
RB_METHOD(mkxpTelemetryDropped);

RB_METHOD(mkxpPlatform);
RB_METHOD(mkxpIsMacHost);
RB_METHOD(mkxpIsWindowsHost);
RB_METHOD(mkxpIsLinuxHost);
RB_METHOD(mkxpIsUsingRosetta);
RB_METHOD(mkxpIsUsingWine);
RB_METHOD(mkxpIsReallyMacHost);
RB_METHOD(mkxpIsReallyLinuxHost);
RB_METHOD(mkxpIsReallyWindowsHost);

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
RB_METHOD(mkxpZlibInflate);
RB_METHOD(mkxpZlibDeflate);

RB_METHOD(mriRgssMain);
RB_METHOD(mriRgssStop);
RB_METHOD(_kernelCaller);

RB_METHOD(mkxpStringToUTF8);
RB_METHOD(mkxpStringToUTF8Bang);

VALUE json2rb(json5pp::value const &v);
json5pp::value rb2json(VALUE v);

RB_METHOD(mkxpParseCSV);

namespace {
static const char *zlibStatusName(int code) {
    switch (code) {
        case Z_OK: return "Z_OK";
        case Z_STREAM_END: return "Z_STREAM_END";
        case Z_NEED_DICT: return "Z_NEED_DICT";
        case Z_ERRNO: return "Z_ERRNO";
        case Z_STREAM_ERROR: return "Z_STREAM_ERROR";
        case Z_DATA_ERROR: return "Z_DATA_ERROR";
        case Z_MEM_ERROR: return "Z_MEM_ERROR";
        case Z_BUF_ERROR: return "Z_BUF_ERROR";
        case Z_VERSION_ERROR: return "Z_VERSION_ERROR";
        default: return "Z_UNKNOWN";
    }
}

static bool tryInflateBuffer(const std::string &input, int windowBits, std::string &output) {
    z_stream stream;
    memset(&stream, 0, sizeof(stream));

    int initStatus = inflateInit2(&stream, windowBits);
    if (initStatus != Z_OK)
        return false;

    stream.next_in = reinterpret_cast<Bytef *>(const_cast<char *>(input.data()));
    stream.avail_in = static_cast<uInt>(input.size());

    std::array<char, 16384> chunk;
    int status = Z_OK;

    do {
        stream.next_out = reinterpret_cast<Bytef *>(chunk.data());
        stream.avail_out = static_cast<uInt>(chunk.size());

        status = ::inflate(&stream, Z_NO_FLUSH);
        if (status != Z_OK && status != Z_STREAM_END) {
            inflateEnd(&stream);
            output.clear();
            return false;
        }

        output.append(chunk.data(), chunk.size() - stream.avail_out);
    } while (status != Z_STREAM_END);

    inflateEnd(&stream);
    return true;
}

static std::string inflateZlibPayload(const std::string &input) {
    if (input.empty())
        return std::string();

    std::string output;
    if (tryInflateBuffer(input, MAX_WBITS + 32, output))
        return output;
    if (tryInflateBuffer(input, MAX_WBITS, output))
        return output;
    if (tryInflateBuffer(input, -MAX_WBITS, output))
        return output;

    throw Exception(Exception::MKXPError, "Failed to inflate Zlib payload");
}

static std::string deflateZlibPayload(const std::string &input, int level) {
    uLongf bound = compressBound(static_cast<uLong>(input.size()));
    std::string output(bound, '\0');
    uLongf outLen = bound;

    int status = compress2(reinterpret_cast<Bytef *>(&output[0]),
                           &outLen,
                           reinterpret_cast<const Bytef *>(input.data()),
                           static_cast<uLong>(input.size()),
                           level);
    if (status != Z_OK) {
        throw Exception(Exception::MKXPError,
                        "Failed to deflate Zlib payload: %s",
                        zlibStatusName(status));
    }

    output.resize(outLen);
    return output;
}
}

static void mriBindingInit() {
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
    
#ifdef MKXPZ_MINIFFI
    MiniFFIBindingInit();
#endif
    
#ifdef MKXPZ_STEAM
    CUSLBindingInit();
#endif
    
    httpBindingInit();
    
    if (rgssVer >= 3) {
        _rb_define_module_function(rb_mKernel, "rgss_main", mriRgssMain);
        _rb_define_module_function(rb_mKernel, "rgss_stop", mriRgssStop);
        
        rb_define_global_const("RGSS_VERSION", rb_utf8_str_new_cstr("3.0.1"));
    } else {
        _rb_define_module_function(rb_mKernel, "print", mriPrint);
        _rb_define_module_function(rb_mKernel, "p", mriP);
        
        rb_define_alias(rb_singleton_class(rb_mKernel), "_mkxp_kernel_caller_alias",
                        "caller");
        _rb_define_module_function(rb_mKernel, "caller", _kernelCaller);
    }
    
    // Essentials 20 and later call these in games that run as RGSS1.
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
    _rb_define_module_function(mod, "telemetry", mkxpTelemetry);
    _rb_define_module_function(mod, "telemetry_dropped", mkxpTelemetryDropped);
    _rb_define_module_function(mod, "desensitize", mkxpDesensitize);
    _rb_define_module_function(mod, "platform", mkxpPlatform);
    
    _rb_define_module_function(mod, "is_mac?", mkxpIsMacHost);
    _rb_define_module_function(mod, "is_rosetta?", mkxpIsUsingRosetta);
    
    _rb_define_module_function(mod, "is_linux?", mkxpIsLinuxHost);
    
    _rb_define_module_function(mod, "is_windows?", mkxpIsWindowsHost);
    _rb_define_module_function(mod, "is_wine?", mkxpIsUsingWine);
    _rb_define_module_function(mod, "is_really_mac?", mkxpIsReallyMacHost);
    _rb_define_module_function(mod, "is_really_linux?", mkxpIsReallyLinuxHost);
    _rb_define_module_function(mod, "is_really_windows?", mkxpIsReallyWindowsHost);
    
    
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
    _rb_define_module_function(mod, "zinflate", mkxpZlibInflate);
    _rb_define_module_function(mod, "zdeflate", mkxpZlibDeflate);
    
    _rb_define_module_function(mod, "parse_csv", mkxpParseCSV);
    
    _rb_define_method(rb_cString, "to_utf8", mkxpStringToUTF8);
    _rb_define_method(rb_cString, "to_utf8!", mkxpStringToUTF8Bang);
    
    VALUE cmod = rb_define_module("CFG");
    _rb_define_module_function(cmod, "[]", mkxpGetJSONSetting);
    _rb_define_module_function(cmod, "[]=", mkxpSetJSONSetting);
    _rb_define_module_function(cmod, "to_hash", mkxpGetAllJSONSettings);
    
    /* Load global constants */
    rb_gv_set("MKXP", Qtrue);
    
    VALUE debug = rb_bool_new(shState->config().editor.debug);
    if (rgssVer == 1)
        rb_gv_set("DEBUG", debug);
    else if (rgssVer >= 2)
        rb_gv_set("TEST", debug);
    
    rb_gv_set("BTEST", rb_bool_new(shState->config().editor.battleTest));
    
#ifdef MKXPZ_BUILD_XCODE
    std::string version = std::string(MKXPZ_VERSION "/") + getPlistValue("GIT_COMMIT_HASH");
    VALUE vers = rb_utf8_str_new_cstr(version.c_str());
#else
    VALUE vers = rb_utf8_str_new_cstr(MKXPZ_VERSION "/" MKXPZ_GIT_HASH);
#endif
    rb_str_freeze(vers);
    rb_define_const(mod, "VERSION", vers);
    
    // Automatically load zlib if it's present -- the correct way this time
    int state;
    rb_eval_string_protect("require('zlib') if !Kernel.const_defined?(:Zlib)", &state);
#if RAPI_FULL < 200
    if (state && !rb_const_defined(rb_cObject, rb_intern("Zlib"))) {
#if RAPI_FULL <= 187
        rb_gv_set("$!", Qnil);
#else
        rb_set_errinfo(Qnil);
#endif
        Init_zlib();
        rb_provide("zlib.so");
        state = 0;
    }
#endif
    if (state) {
        Debug() << "Could not load Zlib. If this is important, make sure Ruby was built with static extensions, or that"
        << ((MKXPZ_PLATFORM == MKXPZ_PLATFORM_MACOS) ? "zlib.bundle" : "zlib.so")
        << "is present and reachable by Ruby's loadpath.";
    }
    
    // Set $stdout and its ilk accordingly on Windows
    // I regret teaching you that word
#ifdef __WIN32__
    if (shState->config().winConsole)
        configureWindowsStreams();
#endif
}

static void showMsg(const std::string &msg) {
    shState->eThread().showMessageBox(msg.c_str());
}

/* The game ends after this one. */
static void showFatalError(const std::string &msg) {
    if (!tellHostAboutFatalError(msg))
        showMsg(msg);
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
    
    showMsg(RSTRING_PTR(dispString));
}


RB_METHOD_GUARD(mriPrint) {
    RB_UNUSED_PARAM;
    
    printP(argc, argv, "to_s", "");
    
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
    return rb_float_new(shState->runTime());
}

RB_METHOD(mkxpDataDirectory) {
    RB_UNUSED_PARAM;
    
    const std::string &path = shState->config().customDataPath;
    const char *s = path.empty() ? "." : path.c_str();
    
    std::string s_nml = shState->fileSystem().normalize(s, 1, 1);
    // Games join this with a bare file name (Essentials 21: DIRECTORY +
    // "Game.rxdata"), as SDL's pref path always ends in a separator. An
    // explicit MKXPZ_SAVE_ROOT is stored without one, so put it back.
    if (s_nml.empty() || s_nml.back() != '/')
        s_nml += '/';
    VALUE ret = rb_utf8_str_new_cstr(s_nml.c_str());

    return ret;
}

RB_METHOD(mkxpSetTitle) {
    RB_UNUSED_PARAM;
    
    VALUE s;
    rb_scan_args(argc, argv, "1", &s);
    SafeStringValue(s);

    std::string title(RSTRING_PTR(s), RSTRING_LEN(s));
    try {
        title = Encoding::convertString(title);
    }
    catch (const Exception &) {
        /* Keep the original bytes if encoding detection fails. */
    }
    title = Encoding::normalizeUTF8ForDisplay(title);

    shState->eThread().requestWindowRename(title);
    return s;
}

RB_METHOD(mkxpGetTitle) {
    RB_UNUSED_PARAM;
    
    rb_check_argc(argc, 0);
    
    return rb_utf8_str_new_cstr(SDL_GetWindowTitle(shState->sdlWindow()));
}

RB_METHOD(mkxpDesensitize) {
    RB_UNUSED_PARAM;
    
    VALUE filename;
    rb_scan_args(argc, argv, "1", &filename);
    SafeStringValue(filename);
    
    return rb_utf8_str_new_cstr(
                                shState->fileSystem().desensitize(RSTRING_PTR(filename)));
}

RB_METHOD(mkxpPuts) {
    RB_UNUSED_PARAM;
    
    const char *str;
    rb_get_args(argc, argv, "z", &str RB_ARG_END);
    
    Debug() << str;
    
    return Qnil;
}

RB_METHOD(mkxpTelemetry) {
    RB_UNUSED_PARAM;

    VALUE message;
    rb_scan_args(argc, argv, "1", &message);
    SafeStringValue(message);

    return rb_bool_new(shState->eThread().enqueueTelemetry(
        RSTRING_PTR(message), static_cast<size_t>(RSTRING_LEN(message))));
}

RB_METHOD(mkxpTelemetryDropped) {
    RB_UNUSED_PARAM;

    return ULONG2NUM(static_cast<unsigned long>(shState->eThread().telemetryDroppedCount()));
}

RB_METHOD(mkxpPlatform) {
    RB_UNUSED_PARAM;
    
#if MKXPZ_PLATFORM == MKXPZ_PLATFORM_MACOS
    std::string platform("macOS");
    
    if (mkxp_sys::isRosetta())
        platform += " (Rosetta)";
    
#elif MKXPZ_PLATFORM == MKXPZ_PLATFORM_WINDOWS
    std::string platform("Windows");
    
    if (mkxp_sys::isWine()) {
        platform += " (Wine - ";
        switch (mkxp_sys::getRealHostType()) {
            case mkxp_sys::WineHostType::Mac:
                platform += "macOS)";
                break;
            default:
                platform += "Linux)";
                break;
        }
    }
#else
    std::string platform("Linux");
#endif
    
    return rb_utf8_str_new_cstr(platform.c_str());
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
    
    return rb_bool_new(MKXPZ_PLATFORM == MKXPZ_PLATFORM_MACOS);
}

RB_METHOD(mkxpIsUsingRosetta) {
    RB_UNUSED_PARAM;
    
    return rb_bool_new(mkxp_sys::isRosetta());
}

RB_METHOD(mkxpIsLinuxHost) {
    RB_UNUSED_PARAM;
    
    return rb_bool_new(MKXPZ_PLATFORM == MKXPZ_PLATFORM_LINUX);
}

RB_METHOD(mkxpIsWindowsHost) {
    RB_UNUSED_PARAM;
    
    return rb_bool_new(MKXPZ_PLATFORM == MKXPZ_PLATFORM_WINDOWS);
}

RB_METHOD(mkxpIsUsingWine) {
    RB_UNUSED_PARAM;
    return rb_bool_new(mkxp_sys::isWine());
}

RB_METHOD(mkxpIsReallyMacHost) {
    RB_UNUSED_PARAM;
    return rb_bool_new(mkxp_sys::getRealHostType() == mkxp_sys::WineHostType::Mac);
}

RB_METHOD(mkxpIsReallyLinuxHost) {
    RB_UNUSED_PARAM;
    return rb_bool_new(mkxp_sys::getRealHostType() == mkxp_sys::WineHostType::Linux);
}

RB_METHOD(mkxpIsReallyWindowsHost) {
    RB_UNUSED_PARAM;
    return rb_bool_new(mkxp_sys::getRealHostType() == mkxp_sys::WineHostType::Windows);
}

RB_METHOD(mkxpUserLanguage) {
    RB_UNUSED_PARAM;
    
    return rb_utf8_str_new_cstr(mkxp_sys::getSystemLanguage().c_str());
}

RB_METHOD(mkxpUserName) {
    RB_UNUSED_PARAM;
    
    // Using the Windows API isn't working with usernames that involve Unicode
    // characters for some dumb reason
#ifdef __WIN32__
    VALUE env = rb_const_get(rb_mKernel, rb_intern("ENV"));
    return rb_funcall(env, rb_intern("[]"), 1, rb_str_new_cstr("USERNAME"));
#else
    return rb_utf8_str_new_cstr(mkxp_sys::getUserName().c_str());
#endif
}

RB_METHOD(mkxpGameTitle) {
    RB_UNUSED_PARAM;
    
    return rb_utf8_str_new_cstr(shState->config().game.title.c_str());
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

RB_METHOD_GUARD(mkxpZlibInflate) {
    RB_UNUSED_PARAM;

    VALUE payload;
    rb_scan_args(argc, argv, "1", &payload);
    SafeStringValue(payload);

    std::string input(RSTRING_PTR(payload), RSTRING_LEN(payload));
    std::string output = inflateZlibPayload(input);
    return rb_str_new(output.data(), static_cast<long>(output.length()));
}
RB_METHOD_GUARD_END

RB_METHOD_GUARD(mkxpZlibDeflate) {
    RB_UNUSED_PARAM;

    VALUE payload, levelValue;
    rb_scan_args(argc, argv, "11", &payload, &levelValue);
    SafeStringValue(payload);

    int level = Z_DEFAULT_COMPRESSION;
    if (levelValue != Qnil)
        level = NUM2INT(levelValue);
    if (level < Z_DEFAULT_COMPRESSION || level > Z_BEST_COMPRESSION) {
        throw Exception(Exception::MKXPError,
                        "Invalid Zlib deflate level: %d",
                        level);
    }

    std::string input(RSTRING_PTR(payload), RSTRING_LEN(payload));
    std::string output = deflateZlibPayload(input, level);
    return rb_str_new(output.data(), static_cast<long>(output.length()));
}
RB_METHOD_GUARD_END

RB_METHOD_GUARD(mkxpStringToUTF8) {
    RB_UNUSED_PARAM;
    
    rb_check_argc(argc, 0);
    
    std::string ret(RSTRING_PTR(self), RSTRING_LEN(self));
    ret = Encoding::convertString(ret);
    
    return rb_utf8_str_new(ret.c_str(), ret.length());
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
    rb_funcall(self, rb_intern("force_encoding"), 1, rb_enc_from_encoding(rb_utf8_encoding()));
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
    
    if (std::system(command.c_str()) != 0) {
        throw Exception(Exception::MKXPError, "Failed to launch \"%s\"", RSTRING_PTR(cmdname));
    }
    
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
                rb_ary_push(col, rb_utf8_str_new(str.c_str(), str.length()));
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
    VALUE cpath = rb_utf8_str_new_cstr(shState->config().userConfPath.c_str());
    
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
    VALUE cpath = rb_utf8_str_new_cstr(shState->config().userConfPath.c_str());
    VALUE f = rb_funcall(rb_cFile, rb_intern("open"), 2, cpath, rb_str_new("w", 1));
    rb_funcall(f, rb_intern("write"), 1, rb_utf8_str_new_cstr(settings.stringify5(json5pp::rule::space_indent<>()).c_str()));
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

#if RAPI_FULL > 187
static VALUE newStringUTF8(const char *string, long length) {
    return rb_enc_str_new(string, length, rb_utf8_encoding());
}
#else
#define newStringUTF8 rb_str_new
#endif

static bool configuredPostloadScriptsExecuted = false;

struct ScriptEvalBreadcrumb {
    std::string origin;
    long index;
    std::string name;
    std::string filename;
};

static bool currentScriptBreadcrumbSet = false;
static ScriptEvalBreadcrumb currentScriptBreadcrumb;
static bool lastCompletedScriptBreadcrumbSet = false;
static ScriptEvalBreadcrumb lastCompletedScriptBreadcrumb;

static std::string sanitizeBreadcrumbField(const std::string &value) {
    if (value.empty())
        return "-";

    std::string sanitized = value;
    for (std::string::size_type i = 0; i < sanitized.size(); ++i) {
        unsigned char ch = static_cast<unsigned char>(sanitized[i]);
        if (ch < 0x20 || ch == 0x7F)
            sanitized[i] = ' ';
        else if (sanitized[i] == '"')
            sanitized[i] = '\'';
    }

    return sanitized;
}

static ScriptEvalBreadcrumb makeScriptEvalBreadcrumb(const char *origin,
                                                     long index,
                                                     const std::string &name,
                                                     const std::string &filename)
{
    ScriptEvalBreadcrumb breadcrumb;
    breadcrumb.origin = origin ? origin : "unknown";
    breadcrumb.index = index;
    breadcrumb.name = name;
    breadcrumb.filename = filename;
    return breadcrumb;
}

static void resetScriptEvalBreadcrumbs() {
    currentScriptBreadcrumbSet = false;
    currentScriptBreadcrumb = ScriptEvalBreadcrumb();
    lastCompletedScriptBreadcrumbSet = false;
    lastCompletedScriptBreadcrumb = ScriptEvalBreadcrumb();
}

static bool shouldEmitScriptEvalBreadcrumb(const ScriptEvalBreadcrumb &breadcrumb) {
    /* Hundreds of synchronous per-section breadcrumbs used to dominate cold
     * startup. Custom launcher scripts are few and always useful; game archive
     * sections are sampled deterministically while the complete current/last
     * state remains in memory for an unsampled exception report. */
    if (breadcrumb.origin != "game") {
        static unsigned int customBreadcrumbCount = 0;
        ++customBreadcrumbCount;
        return customBreadcrumbCount <= 16 || (customBreadcrumbCount % 16) == 0;
    }
    return breadcrumb.index <= 0 || (breadcrumb.index % 64) == 0;
}

static void enqueueScriptDiagnostic(const std::string &message) {
    shState->eThread().enqueueTelemetry(message.data(), message.size());
}

static std::string boundedBreadcrumbField(const std::string &value,
                                          size_t maximumBytes,
                                          bool &truncated)
{
    if (value.size() <= maximumBytes)
        return value;
    truncated = true;
    size_t length = maximumBytes;
    while (length > 0 && length < value.size() &&
           (static_cast<unsigned char>(value[length]) & 0xC0) == 0x80)
        --length;
    return value.substr(0, length);
}

static void emitScriptEvalBreadcrumb(const ScriptEvalBreadcrumb &breadcrumb) {
    if (!shouldEmitScriptEvalBreadcrumb(breadcrumb))
        return;

    bool truncated = false;
    const std::string origin = boundedBreadcrumbField(
        sanitizeBreadcrumbField(breadcrumb.origin), 16, truncated);
    const std::string name = boundedBreadcrumbField(
        sanitizeBreadcrumbField(breadcrumb.name), 48, truncated);
    const std::string filename = boundedBreadcrumbField(
        sanitizeBreadcrumbField(breadcrumb.filename), 72, truncated);
    const std::string lastOriginRaw = lastCompletedScriptBreadcrumbSet
        ? sanitizeBreadcrumbField(lastCompletedScriptBreadcrumb.origin)
        : "-";
    const std::string lastOrigin = boundedBreadcrumbField(lastOriginRaw, 16, truncated);
    const long lastIndex = lastCompletedScriptBreadcrumbSet
        ? lastCompletedScriptBreadcrumb.index
        : -1;
    const std::string lastNameRaw = lastCompletedScriptBreadcrumbSet
        ? sanitizeBreadcrumbField(lastCompletedScriptBreadcrumb.name)
        : "-";
    const std::string lastName = boundedBreadcrumbField(lastNameRaw, 48, truncated);
    const std::string lastFilenameRaw = lastCompletedScriptBreadcrumbSet
        ? sanitizeBreadcrumbField(lastCompletedScriptBreadcrumb.filename)
        : "-";
    const std::string lastFilename = boundedBreadcrumbField(lastFilenameRaw, 72, truncated);

    std::ostringstream message;
    message << "RGSS Eval breadcrumb: origin=" << origin
            << " index=" << breadcrumb.index
            << " name=\"" << name << "\""
            << " file=\"" << filename << "\""
            << " lastOrigin=" << lastOrigin
            << " lastIndex=" << lastIndex
            << " lastName=\"" << lastName << "\""
            << " lastFile=\"" << lastFilename << "\"";
    if (truncated)
        message << " truncated=1";
    enqueueScriptDiagnostic(message.str());
}

static void logCurrentScriptExceptionBreadcrumb() {
    VALUE exc = RPGMRRubyExceptionReport::pendingError();
    if (NIL_P(exc))
        return;

    int formatState = 0;
    VALUE report = RPGMRRubyExceptionReport::collect(exc, &formatState);
    const std::string origin = currentScriptBreadcrumbSet
        ? sanitizeBreadcrumbField(currentScriptBreadcrumb.origin)
        : "-";
    const long index = currentScriptBreadcrumbSet ? currentScriptBreadcrumb.index : -1;
    const std::string name = currentScriptBreadcrumbSet
        ? sanitizeBreadcrumbField(currentScriptBreadcrumb.name)
        : "-";
    const std::string filename = currentScriptBreadcrumbSet
        ? sanitizeBreadcrumbField(currentScriptBreadcrumb.filename)
        : "-";
    const std::string lastName = lastCompletedScriptBreadcrumbSet
        ? sanitizeBreadcrumbField(lastCompletedScriptBreadcrumb.name)
        : "-";
    const std::string classNameString = sanitizeBreadcrumbField(
        NIL_P(report) ? "Ruby exception" :
        RPGMRRubyExceptionReport::stringCopy(rb_ary_entry(report, 0)));
    const std::string messageString = sanitizeBreadcrumbField(
        NIL_P(report) ? "Exception details are unavailable." :
        RPGMRRubyExceptionReport::alertDetail(report));

    fprintf(stderr,
            "RGSS Eval exception: origin=%s index=%ld name=\"%s\" file=\"%s\" class=\"%s\" message=\"%s\" lastCompleted=\"%s\"\n",
            origin.c_str(),
            index,
            name.c_str(),
            filename.c_str(),
            classNameString.c_str(),
            messageString.c_str(),
            lastName.c_str());
    fflush(stderr);
}

static VALUE evalSourceWithBreadcrumb(const std::string &source,
                                      const std::string &filename,
                                      const ScriptEvalBreadcrumb &breadcrumb,
                                      int *state)
{
    currentScriptBreadcrumb = breadcrumb;
    currentScriptBreadcrumbSet = true;
    emitScriptEvalBreadcrumb(breadcrumb);

    int localState = 0;
    int *statePtr = state ? state : &localState;
    VALUE result = RPGMRRubyScriptEvaluation::bytes(
        topSelf, source.data(), source.size(), filename.data(), filename.size(),
        newStringUTF8, statePtr);

    if (*statePtr) {
        logCurrentScriptExceptionBreadcrumb();
    } else {
        lastCompletedScriptBreadcrumb = breadcrumb;
        lastCompletedScriptBreadcrumbSet = true;
        currentScriptBreadcrumbSet = false;
    }

    return result;
}

static int runCustomScript(const std::string &filename) {
    std::string scriptData;
    
    if (!readFileSDL(filename.c_str(), scriptData)) {
        return RPGMRRubyScriptEvaluation::missingFile(filename.c_str());
    }
    
    int state = 0;
    const ScriptEvalBreadcrumb breadcrumb =
        makeScriptEvalBreadcrumb("custom", -1, filename, filename);
    evalSourceWithBreadcrumb(scriptData, filename, breadcrumb, &state);
    return state;
}

static int runConfiguredPostloadScriptsIfNeeded() {
    if (configuredPostloadScriptsExecuted)
        return 0;

    const Config &conf = shState->rtData().config;
    for (std::vector<std::string>::const_iterator i = conf.postloadScripts.begin();
         i != conf.postloadScripts.end(); ++i)
    {
        if (shState->rtData().rqTerm)
            return 0;
        const int state = runCustomScript(*i);
        if (state)
            return state;
    }

    configuredPostloadScriptsExecuted = true;
    return 0;
}

RB_METHOD_GUARD(mriRgssMain) {
    RB_UNUSED_PARAM;

    /* Propagate only after the helper's native buffers have left scope. */
    const int postloadState = runConfiguredPostloadScriptsIfNeeded();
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
    VALUE args[] = {rb_utf8_str_new_cstr(":in `<main>'"), rb_utf8_str_new_cstr("")};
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
    RPGMRRubyScriptEvaluation::named(topSelf, string, filename,
        std::strlen(filename), rb_utf8_str_new, &state);
    return state == 0;
}

static bool replaceAllExact(std::string &source,
                            const std::string &needle,
                            const std::string &replacement)
{
    bool changed = false;
    std::string::size_type searchPos = 0;

    while ((searchPos = source.find(needle, searchPos)) != std::string::npos) {
        source.replace(searchPos, needle.length(), replacement);
        searchPos += replacement.length();
        changed = true;
    }

    return changed;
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

static bool isRubyWhitespace(char c)
{
    return c == ' ' || c == '\t' || c == '\r' || c == '\n' || c == '\f' || c == '\v';
}

static bool isRubyIdentifierCharacter(char c)
{
    return (c >= 'A' && c <= 'Z') ||
           (c >= 'a' && c <= 'z') ||
           (c >= '0' && c <= '9') ||
           c == '_';
}

static bool isRubySymbolLiteralStart(char c)
{
    return isRubyIdentifierCharacter(c) || c == '\'' || c == '"';
}

static bool isRubySymbolLiteralPrefixCharacter(char c)
{
    switch (c) {
    case ',':
    case '(':
    case '[':
    case '{':
    case '=':
    case '!':
    case '<':
    case '>':
    case '+':
    case '-':
    case '*':
    case '/':
    case '%':
    case '&':
    case '|':
    case '^':
    case '~':
    case '?':
        return true;
    default:
        return false;
    }
}

static bool isRubySymbolLiteralPrefixKeyword(const std::string &line,
                                             std::string::size_type searchStart,
                                             std::string::size_type previousTokenEnd)
{
    if (previousTokenEnd <= searchStart ||
        !isRubyIdentifierCharacter(line[previousTokenEnd - 1])) {
        return false;
    }

    std::string::size_type tokenStart = previousTokenEnd;
    while (tokenStart > searchStart &&
           isRubyIdentifierCharacter(line[tokenStart - 1])) {
        --tokenStart;
    }

    const std::string token =
        line.substr(tokenStart, previousTokenEnd - tokenStart);
    return token == "return" ||
           token == "next" ||
           token == "break" ||
           token == "yield" ||
           token == "raise" ||
           token == "throw" ||
           token == "catch" ||
           token == "then" ||
           token == "if" ||
           token == "unless" ||
           token == "while" ||
           token == "until" ||
           token == "and" ||
           token == "or" ||
           token == "not";
}

static std::string::size_type firstNonWhitespace(const std::string &line,
                                                 std::string::size_type start,
                                                 std::string::size_type end)
{
    while (start < end && isRubyWhitespace(line[start])) {
        ++start;
    }

    return start;
}

static std::string::size_type lastNonWhitespace(const std::string &line,
                                                std::string::size_type start,
                                                std::string::size_type end)
{
    while (end > start && isRubyWhitespace(line[end - 1])) {
        --end;
    }

    return end;
}

static bool isRubySymbolLiteralColon(const std::string &line,
                                     std::string::size_type colonPos,
                                     std::string::size_type searchStart,
                                     std::string::size_type codeEnd);

static std::string::size_type findTopLevelWhenColon(const std::string &line,
                                                    std::string::size_type searchStart,
                                                    std::string::size_type end)
{
    bool inSingleQuotedString = false;
    bool inDoubleQuotedString = false;
    bool escaped = false;
    int parenDepth = 0;
    int bracketDepth = 0;
    int braceDepth = 0;
    bool sawTernaryQuestion = false;

    for (std::string::size_type index = searchStart; index < end; ++index) {
        const char character = line[index];
        if (inSingleQuotedString || inDoubleQuotedString) {
            if (escaped) {
                escaped = false;
            } else if (character == '\\') {
                escaped = true;
            } else if (inSingleQuotedString && character == '\'') {
                inSingleQuotedString = false;
            } else if (inDoubleQuotedString && character == '"') {
                inDoubleQuotedString = false;
            }
            continue;
        }

        switch (character) {
        case '\'':
            inSingleQuotedString = true;
            break;
        case '"':
            inDoubleQuotedString = true;
            break;
        case '(':
            ++parenDepth;
            break;
        case ')':
            if (parenDepth > 0) {
                --parenDepth;
            }
            break;
        case '[':
            ++bracketDepth;
            break;
        case ']':
            if (bracketDepth > 0) {
                --bracketDepth;
            }
            break;
        case '{':
            ++braceDepth;
            break;
        case '}':
            if (braceDepth > 0) {
                --braceDepth;
            }
            break;
        case '?':
            if (parenDepth == 0 && bracketDepth == 0 && braceDepth == 0) {
                sawTernaryQuestion = true;
            }
            break;
        case ':':
            if (parenDepth == 0 && bracketDepth == 0 && braceDepth == 0) {
                const bool namespaceColon = (index > 0 && line[index - 1] == ':') ||
                                            (index + 1 < line.size() && line[index + 1] == ':');
                const bool symbolLiteralColon =
                    isRubySymbolLiteralColon(line, index, searchStart, end);
                if (!namespaceColon && !sawTernaryQuestion && !symbolLiteralColon) {
                    return index;
                }
            }
            break;
        default:
            break;
        }
    }

    return std::string::npos;
}

static bool isRubySymbolLiteralColon(const std::string &line,
                                     std::string::size_type colonPos,
                                     std::string::size_type searchStart,
                                     std::string::size_type codeEnd)
{
    if (colonPos + 1 >= codeEnd || !isRubySymbolLiteralStart(line[colonPos + 1])) {
        return false;
    }

    const std::string::size_type previousTokenEnd =
        lastNonWhitespace(line, searchStart, colonPos);
    if (previousTokenEnd <= searchStart) {
        return true;
    }

    return isRubySymbolLiteralPrefixCharacter(line[previousTokenEnd - 1]) ||
           isRubySymbolLiteralPrefixKeyword(line, searchStart, previousTokenEnd);
}

static bool normalizeLegacyWhenColonCaseSyntax(std::string &source)
{
    bool changed = false;
    std::string normalized;
    normalized.reserve(source.size());

    std::string::size_type lineStart = 0;
    while (lineStart < source.size()) {
        std::string::size_type lineEnd = source.find('\n', lineStart);
        const bool hasNewline = lineEnd != std::string::npos;
        if (!hasNewline) {
            lineEnd = source.size();
        }

        std::string line = source.substr(lineStart, lineEnd - lineStart);
        std::string::size_type codeStart = firstNonWhitespace(line, 0, line.size());

        if (line.compare(codeStart, 4, "when") == 0) {
            const std::string::size_type afterWhen = codeStart + 4;
            const bool keywordBoundary = afterWhen >= line.size() ||
                                         !isRubyIdentifierCharacter(line[afterWhen]);
            if (keywordBoundary) {
                std::string::size_type commentPos = line.find('#', afterWhen);
                std::string::size_type codeEnd = commentPos == std::string::npos
                                                 ? line.size()
                                                 : commentPos;
                const std::string::size_type colonPos =
                    findTopLevelWhenColon(line, afterWhen, codeEnd);

                if (colonPos != std::string::npos && colonPos < codeEnd) {
                    const std::string::size_type payloadStart =
                        firstNonWhitespace(line, colonPos + 1, codeEnd);
                    if (payloadStart >= codeEnd) {
                        line.erase(colonPos, 1);
                    } else {
                        line.replace(colonPos, 1, " then ");
                    }
                    changed = true;
                }
            }
        }

        normalized.append(line);
        if (hasNewline) {
            normalized.push_back('\n');
        }

        lineStart = hasNewline ? lineEnd + 1 : source.size();
    }

    if (changed) {
        source.swap(normalized);
    }

    return changed;
}

static bool normalizePokemonZLoadScreenRetry(std::string &source)
{
    bool changed = false;
    std::string normalized;
    normalized.reserve(source.size());

    std::string::size_type lineStart = 0;
    while (lineStart < source.size()) {
        std::string::size_type lineEnd = source.find('\n', lineStart);
        const bool hasNewline = lineEnd != std::string::npos;
        if (!hasNewline) {
            lineEnd = source.size();
        }

        std::string line = source.substr(lineStart, lineEnd - lineStart);
        const std::string::size_type codeStart = firstNonWhitespace(line, 0, line.size());
        const std::string::size_type codeEnd = lastNonWhitespace(line, codeStart, line.size());
        if (line.compare(codeStart, codeEnd - codeStart, "retry if deleting==false") == 0) {
            normalized.append(line, 0, codeStart);
            normalized.append("next if deleting==false");
            normalized.append(line, codeEnd, std::string::npos);
            changed = true;
        } else {
            normalized.append(line);
        }

        if (hasNewline) {
            normalized.push_back('\n');
        }

        lineStart = hasNewline ? lineEnd + 1 : source.size();
    }

    if (changed) {
        source.swap(normalized);
    }

    return changed;
}

static bool normalizePokemonZJSONRegexEscapes(std::string &source)
{
    bool changed = false;
    std::string normalized;
    normalized.reserve(source.size());

    const std::string legacyRange = "\\x00-\\x1f\\x7f-\\x9f";
    const std::string ruby3Range = "\\u0000-\\u001f\\u007f-\\u009f";

    std::string::size_type lineStart = 0;
    while (lineStart < source.size()) {
        std::string::size_type lineEnd = source.find('\n', lineStart);
        const bool hasNewline = lineEnd != std::string::npos;
        if (!hasNewline) {
            lineEnd = source.size();
        }

        std::string line = source.substr(lineStart, lineEnd - lineStart);
        if (line.find("stringLiterals=") != std::string::npos) {
            const std::string::size_type rangePos = line.find(legacyRange);
            if (rangePos != std::string::npos) {
                line.replace(rangePos, legacyRange.size(), ruby3Range);
                changed = true;
            }
        }

        normalized.append(line);
        if (hasNewline) {
            normalized.push_back('\n');
        }

        lineStart = hasNewline ? lineEnd + 1 : source.size();
    }

    if (changed) {
        source.swap(normalized);
    }

    return changed;
}

static bool normalizePokemonZFileMixinByteReaders(std::string &source)
{
    bool changed = false;
    std::string normalized;
    normalized.reserve(source.size() + 256);

    const std::string fgetbConversion = "ret=ret.unpack(\"C\")[0] if ret.is_a?(String)";
    const std::string byteConversion = "i=i.unpack(\"C\")[0] if i.is_a?(String)";
    const bool alreadyHasFgetbConversion = source.find(fgetbConversion) != std::string::npos;
    const bool alreadyHasByteConversion = source.find(byteConversion) != std::string::npos;

    std::string::size_type lineStart = 0;
    while (lineStart < source.size()) {
        std::string::size_type lineEnd = source.find('\n', lineStart);
        const bool hasNewline = lineEnd != std::string::npos;
        if (!hasNewline) {
            lineEnd = source.size();
        }

        std::string line = source.substr(lineStart, lineEnd - lineStart);
        const bool hasCarriageReturn = !line.empty() && line.back() == '\r';
        const std::string codeLine = hasCarriageReturn ? line.substr(0, line.size() - 1) : line;
        const std::string::size_type codeStart = firstNonWhitespace(codeLine, 0, codeLine.size());
        const std::string indentation = codeLine.substr(0, codeStart);

        normalized.append(line);
        if (hasNewline) {
            normalized.push_back('\n');
        }

        auto appendSyntheticLine = [&](const std::string &text) {
            normalized.append(indentation);
            normalized.append(text);
            if (hasCarriageReturn) {
                normalized.push_back('\r');
            }
            if (hasNewline) {
                normalized.push_back('\n');
            }
        };

        if (!alreadyHasFgetbConversion && codeLine.find("ret=i || 0") != std::string::npos) {
            appendSyntheticLine(fgetbConversion);
            changed = true;
        } else if (!alreadyHasByteConversion && codeLine.find("break if !i") != std::string::npos) {
            appendSyntheticLine(byteConversion);
            changed = true;
        }

        lineStart = hasNewline ? lineEnd + 1 : source.size();
    }

    if (changed) {
        source.swap(normalized);
    }

    return changed;
}

static bool normalizeLegacySingleByteStringIndexReads(std::string &source)
{
    return replaceAllExact(source,
                           "file.read(1)[0]",
                           "file.read(1).unpack(\"C\")[0]");
}

static bool normalizePokemonLegacyMoveEffectInvalidBreaks(std::string &source)
{
    bool changed = false;
    changed |= replaceAllExact(source,
                               "break if !opponent.pbCanParalyze?(false)",
                               "return hadeffect if !opponent.pbCanParalyze?(false)");
    changed |= replaceAllExact(source,
                               "break if !opponent.pbCanBurn?(false)",
                               "return hadeffect if !opponent.pbCanBurn?(false)");
    changed |= replaceAllExact(source,
                               "break if !opponent.pbCanFreeze?(false)",
                               "return hadeffect if !opponent.pbCanFreeze?(false)");
    return changed;
}

static bool normalizePokemonLegacyLoadInvalidRetry(std::string &source)
{
    return replaceAllExact(source,
                           "retry if deleting==false",
                           "next if deleting==false");
}

static std::string sha256Hex(const std::string &source)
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

static bool normalizeRealideaOptionalAttributeRescues(
    long scriptIndex,
    const std::string &scriptName,
    std::string &source,
    std::vector<std::string> &appliedNormalizations)
{
    const char *profile = std::getenv("MKXPZ_CERTIFIED_RUNTIME_PROFILE");
    if (!profile || std::strcmp(profile, "pokemon_realidea") != 0)
        return false;

    const char *expectedHash = 0;
    size_t expectedCount = 0;
    if (scriptIndex == 33 && scriptName == "TilemapLoader") {
        expectedHash =
            "ff0b37278e4f5c66f20f5f0e0868eb42703f9d834a91ec0a34b527c7f1472bdd";
        expectedCount = 1;
    } else if (scriptIndex == 131 && scriptName == "Marin Quests") {
        expectedHash =
            "8bc869e8a19f0ccab9da7c8e97703ad615965a3f12a90b52dd9279eefe8e61b4";
        expectedCount = 34;
    } else if (scriptIndex == 185 && scriptName == "Poketch") {
        expectedHash =
            "9aa24ba914b9fcebeed3681c254d5adb9edf197855553bcb4d6bddaee2c92dd1";
        expectedCount = 2;
    } else {
        return false;
    }

    if (sha256Hex(source) != expectedHash) {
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
    appliedNormalizations.push_back(
        "realidea_optional_attribute_rescue_v1");
    return true;
}

static bool normalizeRealideaGraphicsDirectoryProbe(
    long scriptIndex,
    const std::string &scriptName,
    std::string &source,
    std::vector<std::string> &appliedNormalizations)
{
    const char *profile = std::getenv("MKXPZ_CERTIFIED_RUNTIME_PROFILE");
    if (!profile || std::strcmp(profile, "pokemon_realidea") != 0 ||
        scriptIndex != 50 || scriptName != "SpriteWindow") {
        return false;
    }

    /* Realidea asks pbGetFileChar("Graphics/Characters/") while creating a
     * new game. Windows rejects the directory probe in the game's rescued
     * path, but Ruby 3 surfaces Errno::EISDIR from File#read. The certified
     * SpriteWindow source intentionally mixes LF and CRLF, so match only this
     * exact context while treating those two newline encodings as equivalent. */
    static const char expectedHash[] =
        "ce2633916ae0baa90ee7c9e6caa4f03008712186b5b632461e3a56da8ff85e67";
    if (sha256Hex(source) != expectedHash) {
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
    appliedNormalizations.push_back("realidea_graphics_directory_probe_v2");
    return true;
}

static bool normalizeRealideaSavestate(long scriptIndex,
                                       const std::string &scriptName,
                                       std::string &source,
                                       std::vector<std::string> &appliedNormalizations)
{
    const char *profile = std::getenv("MKXPZ_CERTIFIED_RUNTIME_PROFILE");
    if (!profile || std::strcmp(profile, "pokemon_realidea") != 0 ||
        scriptIndex != 308 || scriptName != "Savestate") {
        return false;
    }

    static const char expectedHash[] =
        "407b81265b0c446d63d62f28285125dcb40bf59eb8cb1f13a0b13187dcd594c3";
    const std::string actualHash = sha256Hex(source);
    if (actualHash != expectedHash) {
        Debug() << "Realidea Savestate normalization rejected: hash mismatch";
        return false;
    }

    const std::string crlfNeedle =
        "  $ItemData = readItemList(\"Data/items.dat\")\r\n"
        "  unless safeExists?(savefile)\r\n"
        "    pbPlayBuzzerSE\r\n"
        "    next\r\n"
        "  end\r\n";
    const std::string crlfReplacement =
        "  $ItemData = readItemList(\"Data/items.dat\")\r\n"
        "  unless safeExists?(savefile)\r\n"
        "    pbPlayBuzzerSE\r\n"
        "    return\r\n"
        "  end\r\n";

    if (!replaceAllExact(source, crlfNeedle, crlfReplacement)) {
        Debug() << "Realidea Savestate normalization rejected: context mismatch";
        return false;
    }

    appliedNormalizations.push_back("realidea_savestate_invalid_next_to_return_v1");
    return true;
}

static bool normalizeRealideaAudioUtilities(
    long scriptIndex,
    const std::string &scriptName,
    std::string &source,
    std::vector<std::string> &appliedNormalizations)
{
    const char *profile = std::getenv("MKXPZ_CERTIFIED_RUNTIME_PROFILE");
    if (!profile || std::strcmp(profile, "pokemon_realidea") != 0 ||
        scriptIndex != 46 || scriptName != "AudioUtilities") {
        return false;
    }

    static const char expectedHash[] =
        "d00c066a619a0ec8e89cce5cba1a19f29a3143c9bcd583931628aa82e57045c6";
    if (sha256Hex(source) != expectedHash) {
        Debug() << "Realidea AudioUtilities normalization rejected: hash mismatch";
        return false;
    }

    if (!replaceExactCount(
            source,
            "file.read(1)[0]",
            "file.read(1).unpack(\"C\")[0]",
            5)) {
        Debug() << "Realidea AudioUtilities normalization rejected: occurrence mismatch";
        return false;
    }

    appliedNormalizations.push_back("realidea_audio_utilities_byte_read_v2");
    return true;
}

static bool normalizeRealideaFileMixinByteReaders(
    long scriptIndex,
    const std::string &scriptName,
    std::string &source,
    std::vector<std::string> &appliedNormalizations)
{
    const char *profile = std::getenv("MKXPZ_CERTIFIED_RUNTIME_PROFILE");
    if (!profile || std::strcmp(profile, "pokemon_realidea") != 0 ||
        scriptIndex != 40 || scriptName != "File_Mixins") {
        return false;
    }

    static const char expectedHash[] =
        "8e472fe3b36436b7bc7a09624b639ca2da92bc391039a59dac092012eaa52b68";
    if (sha256Hex(source) != expectedHash) {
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
    appliedNormalizations.push_back("realidea_file_mixin_byte_readers_v1");
    return true;
}

static bool normalizeUraniumStringInputConstructor(
    long scriptIndex,
    const std::string &scriptName,
    std::string &source,
    std::vector<std::string> &appliedNormalizations)
{
    const char *profile = std::getenv("MKXPZ_CERTIFIED_RUNTIME_PROFILE");
    if (!profile || std::strcmp(profile, "pokemon_uranium") != 0 ||
        scriptIndex != 51 || scriptName != "FileTests v17") {
        return false;
    }

    static const char expectedHash[] =
        "2b5ebb9fabc1d156e5b25c8e82da4c71ed70329e41353e6590de30251dfde7af";
    if (sha256Hex(source) != expectedHash) {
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
        "        f.close if f && !f.closed?\r\n"
        "      end\r\n"
        "    end\r\n"
        "    alias open new\r\n";
    if (!replaceAllExact(source, needle, replacement)) {
        Debug() << "Uranium StringInput normalization rejected: context mismatch";
        return false;
    }

    appliedNormalizations.push_back("uranium_string_input_block_constructor_v1");
    return true;
}

static bool normalizeUraniumWikiJSONLookbehind(
    long scriptIndex,
    const std::string &scriptName,
    std::string &source,
    std::vector<std::string> &appliedNormalizations)
{
    const char *profile = std::getenv("MKXPZ_CERTIFIED_RUNTIME_PROFILE");
    if (!profile || std::strcmp(profile, "pokemon_uranium") != 0 ||
        scriptIndex != 253 || scriptName != "GENERATE WIKI PAGES") {
        return false;
    }

    /* Ruby 1.8 rejects the negative lookbehind used only by Uranium's wiki
     * JSON helper, which prevents the complete script archive from loading
     * even though the editor-only helper is never invoked during gameplay.
     * Reverse the string so the same immediate-neighbour condition can use a
     * Ruby 1.8-compatible negative lookahead. Reversing the result restores
     * every original byte while also handling adjacent quotes independently.
     * The archive hash and exact line keep this patch limited to the certified
     * Uranium 1.3.2 script. */
    static const char expectedHash[] =
        "6576d744955d460274ee098b24f0ed6e5df5b74a8ead18e74860577548b9fbf8";
    if (sha256Hex(source) != expectedHash) {
        Debug() << "Uranium wiki JSON normalization rejected: hash mismatch";
        return false;
    }

    const std::string needle =
        "    ret='\"'+self.gsub(/(?<!\\\\)\"/, '\\\\\"')+'\"'\r\n";
    const std::string replacement =
        "    ret=\"\\\"\" + self.reverse.gsub(/\"(?!\\\\)/) { \"\\\"\\\\\" }.reverse + \"\\\"\"\r\n";
    if (!replaceAllExact(source, needle, replacement)) {
        Debug() << "Uranium wiki JSON normalization rejected: context mismatch";
        return false;
    }

    appliedNormalizations.push_back("uranium_wiki_json_ruby18_lookbehind_v1");
    return true;
}

static bool normalizeLegacyScriptSource(long scriptIndex,
                                        const std::string &scriptName,
                                        std::string &source,
                                        std::vector<std::string> &appliedNormalizations)
{
    bool changed = false;
    const char *profile = std::getenv("MKXPZ_CERTIFIED_RUNTIME_PROFILE");
    const bool closedRealideaAudioUtilities =
        profile && std::strcmp(profile, "pokemon_realidea") == 0 &&
        scriptIndex == 46 && scriptName == "AudioUtilities";

    if (normalizeUraniumStringInputConstructor(
            scriptIndex, scriptName, source, appliedNormalizations)) {
        changed = true;
    }

    if (normalizeUraniumWikiJSONLookbehind(
            scriptIndex, scriptName, source, appliedNormalizations)) {
        changed = true;
    }

    if (normalizeRealideaOptionalAttributeRescues(
            scriptIndex, scriptName, source, appliedNormalizations)) {
        changed = true;
    }

    if (normalizeRealideaSavestate(scriptIndex, scriptName, source, appliedNormalizations)) {
        changed = true;
    }

    if (normalizeRealideaGraphicsDirectoryProbe(
            scriptIndex, scriptName, source, appliedNormalizations)) {
        changed = true;
    }

    if (normalizeRealideaAudioUtilities(
            scriptIndex, scriptName, source, appliedNormalizations)) {
        changed = true;
    }

    if (normalizeRealideaFileMixinByteReaders(
            scriptIndex, scriptName, source, appliedNormalizations)) {
        changed = true;
    }

#if RAPI_FULL <= 187
    if (rpgmrScriptNormalizer::escapeBracesWithNothingToRepeat(source)) {
        appliedNormalizations.push_back("ruby18_leading_regex_brace");
        changed = true;
    }
#endif

    if (normalizeLegacyWhenColonCaseSyntax(source)) {
        appliedNormalizations.push_back("ruby18_when_colon_case");
        changed = true;
    }

    if (normalizePokemonZJSONRegexEscapes(source)) {
        appliedNormalizations.push_back("legacy_json_regex_escapes");
        changed = true;
    }

    if (!closedRealideaAudioUtilities &&
        normalizeLegacySingleByteStringIndexReads(source)) {
        appliedNormalizations.push_back("legacy_single_byte_string_index_reads");
        changed = true;
    }

    if (scriptName == "PScreen_Load") {
        if (normalizePokemonZLoadScreenRetry(source)) {
            appliedNormalizations.push_back("pokemon_z_load_retry_to_next");
            changed = true;
        }
    }

    if (scriptName == "File_Mixins") {
        if (normalizePokemonZFileMixinByteReaders(source)) {
            appliedNormalizations.push_back("pokemon_z_file_fgetb_byte_to_integer");
            changed = true;
        }
    }

    if (scriptName == "PokeBattle_Battler") {
        const std::string danglingConditionalNeedle =
            "          power=120 if movedata.function==0x71 || # Counter\n"
            "                       movedata.function==0x72 || # Mirror Coat\n"
            "                       movedata.function==0x73 || # Metal Burst\n"
            "          power=80 if movedata.function==0x6A ||  # SonicBoom\n";
        const std::string danglingConditionalReplacement =
            "          power=120 if movedata.function==0x71 || # Counter\n"
            "                       movedata.function==0x72 || # Mirror Coat\n"
            "                       movedata.function==0x73    # Metal Burst\n"
            "          power=80 if movedata.function==0x6A ||  # SonicBoom\n";

        if (replaceAllExact(source, danglingConditionalNeedle, danglingConditionalReplacement)) {
            appliedNormalizations.push_back("legacy_conditional_parse");
            changed = true;
        }
    }

    if (scriptName == "PokeBattle_MoveEffects") {
        if (normalizePokemonLegacyMoveEffectInvalidBreaks(source)) {
            appliedNormalizations.push_back("legacy_move_effect_invalid_break_to_return");
            changed = true;
        }
    }

    if (scriptName == "PokemonLoad") {
        if (normalizePokemonLegacyLoadInvalidRetry(source)) {
            appliedNormalizations.push_back("legacy_load_invalid_retry_to_next");
            changed = true;
        }
    }

    return changed;
}


#define SCRIPT_SECTION_FMT (rgssVer >= 3 ? "{%04ld}" : "Section%03ld")

static void runRMXPScripts(BacktraceData &btData) {
    const Config &conf = shState->rtData().config;
    const std::string &scriptPack = conf.game.scripts;
    
    if (scriptPack.empty()) {
        showFatalError("No script file has been specified. Check the game's INI and try again.");
        return;
    }
    
    if (!shState->fileSystem().exists(scriptPack.c_str())) {
        showFatalError("Unable to load scripts from '" + scriptPack + "'");
        return;
    }
    
    VALUE scriptArray;
    
    /* We checked if Scripts.rxdata exists, but something might
     * still go wrong */
    int loadState = 0;
    try {
        scriptArray = loadScriptArchive(scriptPack.c_str(), &loadState);
    } catch (const Exception &e) {
        showFatalError(std::string("Failed to read script data: ") + e.msg);
        return;
    }
    if (loadState)
        return;
    
    if (RPGMRScriptArchive::validate(scriptArray))
        return;

    const long scriptCount = RARRAY_LEN(scriptArray);

    const char *runtimeProfile =
        std::getenv("MKXPZ_CERTIFIED_RUNTIME_PROFILE");
    const bool requiresRealideaOptionalAttributes =
        runtimeProfile &&
        std::strcmp(runtimeProfile, "pokemon_realidea") == 0;

    try {
        std::vector<RPGMRScriptArchive::Source> preparedScripts;
        preparedScripts.reserve(static_cast<size_t>(scriptCount));
        size_t realideaOptionalAttributeApplications = 0;
        
        for (long i = 0; i < scriptCount; ++i) {
            VALUE script = rb_ary_entry(scriptArray, i);
            
            VALUE scriptName = rb_ary_entry(script, 1);
            VALUE scriptString = rb_ary_entry(script, 2);
            const char *scriptNameCStr = RSTRING_PTR(scriptName);

            if (requiresRealideaOptionalAttributes &&
                (((std::strcmp(scriptNameCStr, "TilemapLoader") == 0) &&
                     i != 33) ||
                    (i == 33 &&
                     std::strcmp(scriptNameCStr, "TilemapLoader") != 0) ||
                    (std::strcmp(scriptNameCStr, "Marin Quests") == 0 &&
                     i != 131) ||
                    (i == 131 &&
                     std::strcmp(scriptNameCStr, "Marin Quests") != 0) ||
                    (std::strcmp(scriptNameCStr, "Poketch") == 0 &&
                     i != 185) ||
                    (i == 185 &&
                     std::strcmp(scriptNameCStr, "Poketch") != 0))) {
                throw Exception(
                    Exception::MKXPError,
                    "Certified Realidea optional attribute normalization "
                    "failed: script missing or moved");
            }
            
            RPGMRScriptArchive::Source prepared;
            prepared.name.assign(scriptNameCStr, RSTRING_LEN(scriptName));
            prepared.source = RPGMRScriptArchive::decode(
                RSTRING_PTR(scriptString), RSTRING_LEN(scriptString), i);
            normalizeLegacyScriptSource(
                i,
                scriptNameCStr,
                prepared.source,
                prepared.normalizations);
            for (std::vector<std::string>::const_iterator normalization =
                     prepared.normalizations.begin();
                 normalization != prepared.normalizations.end();
                 ++normalization) {
                    if (*normalization ==
                        "realidea_optional_attribute_rescue_v1") {
                        ++realideaOptionalAttributeApplications;
                    }
            }

            if (requiresRealideaOptionalAttributes &&
                realideaOptionalAttributeApplications > 3) {
                throw Exception(
                    Exception::MKXPError,
                    "Certified Realidea optional attribute normalization "
                    "failed: duplicate certified script application");
            }

            preparedScripts.push_back(std::move(prepared));
        }

        if (requiresRealideaOptionalAttributes &&
            realideaOptionalAttributeApplications != 3) {
            throw Exception(
                Exception::MKXPError,
                "Certified Realidea optional attribute normalization "
                "failed: required scripts were not applied exactly once");
        }

        // All decoding and certified normalization succeeds before publication.
        // Ruby allocations stay inside the protected callback; the vector stays
        // outside, so a Ruby exception cannot bypass its destructors.
        int publicationState = 0;
        scriptArray = RPGMRScriptArchive::publish(
            scriptArray, preparedScripts, newStringUTF8, &publicationState);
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

    /* Execute preloaded scripts */
    for (std::vector<std::string>::const_iterator i = conf.preloadScripts.begin();
         i != conf.preloadScripts.end(); ++i)
    {
        if (shState->rtData().rqTerm)
            return;
        if (runCustomScript(*i))
            return;
    }
    
    VALUE exc = rb_gv_get("$!");
    if (exc != Qnil)
        return;
    
    while (true) {
        for (long i = 0; i < scriptCount; ++i) {
            if (shState->rtData().rqTerm)
                break;
            
            RPGMRScriptArchive::Entry entry = {scriptArray, i, 3, Qnil, Qnil};
            if (RPGMRScriptArchive::readEntry(entry))
                return;
            const std::string scriptNameStorage(RSTRING_PTR(entry.name),
                                                 RSTRING_LEN(entry.name));
            const char *scriptName = scriptNameStorage.c_str();

            // RGSS3 games run them from rgss_main instead.
            if (!configuredPostloadScriptsExecuted && rgssVer < 3) {
                bool isMainScript = scriptName && strcmp(scriptName, "Main") == 0;
                bool isLastScript = i == (scriptCount - 1);
                if (isMainScript || isLastScript) {
                    if (runConfiguredPostloadScriptsIfNeeded() || shState->rtData().rqTerm)
                        return;
                    VALUE exc = rb_gv_get("$!");
                    if (exc != Qnil)
                        return;
                }
            }

            // Configured postloads may replace a decoded source. Read it only
            // after those hooks, retaining their existing effect on this entry.
            if (RPGMRScriptArchive::readEntry(entry))
                return;
            const std::string source(RSTRING_PTR(entry.source),
                                     RSTRING_LEN(entry.source));
            char buf[512];
            if (conf.useScriptNames)
                snprintf(buf, sizeof(buf), "%03ld:%s", i, scriptName);
            else
                snprintf(buf, sizeof(buf), SCRIPT_SECTION_FMT, i);
            // buf is NUL-terminated even when snprintf truncates a long name.
            // Its return value would include bytes that were not written.
            btData.scriptNames.insert(buf, scriptName);
            
            
            // if the script name starts with |s|, only execute
            // it if "s" is the same first letter as the platform
            // we're running on
            
            // |W| - Windows, |M| - Mac OS X, |L| - Linux
            
            // Adding a 'not' symbol means it WON'T run on that
            // platform (i.e. |!W| won't run on Windows)
            /*
             if (scriptName[0] == '|') {
             int len = strlen(scriptName);
             if (len > 2) {
             if (scriptName[1] == '!' && len > 3 &&
             scriptName[3] == scriptName[0]) {
             if (toupper(scriptName[2]) == platform[0])
             continue;
             }
             if (scriptName[2] == scriptName[0] &&
             toupper(scriptName[1]) != platform[0])
             continue;
             }
             }
             */
            
            int state;
            const ScriptEvalBreadcrumb breadcrumb =
                makeScriptEvalBreadcrumb("game", i, scriptName ? scriptName : "", buf);

            evalSourceWithBreadcrumb(source, breadcrumb.filename, breadcrumb, &state);
            if (state)
                break;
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
    showFatalError(message);
}


static void mriBindingRun();

// Ruby finds live objects on the machine stack by scanning from its stack
// root down to the current frame. The root must sit above every frame that
// keeps Ruby values: the script loader is inlined into mriBindingRun, and a
// root declared there could land below the loader's own locals and let the
// collector free the script archive being published.
static void mriBindingExecute() {
    RUBY_INIT_STACK;
    mriBindingRun();
}

static __attribute__((noinline)) void mriBindingRun() {
    Config &conf = shState->rtData().config;
    configuredPostloadScriptsExecuted = false;
    resetScriptEvalBreadcrumbs();
    
#if RAPI_MAJOR >= 2
    /* Normally only a ruby executable would do a sysinit,
     * but not doing it will lead to crashes due to closed
     * stdio streams on some platforms (eg. Windows) */
    int argc = 0;
    char **argv = 0;
    ruby_sysinit(&argc, &argv);
    
    ruby_init();
    
    std::vector<const char*> rubyArgsC{"mkxp-z"};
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
        showFatalError("An error occurred while initializing Ruby. (Invalid JIT settings?)");
        ruby_cleanup(state);
        shState->rtData().rqTermAck.set();
        return;
    }
    rb_enc_set_default_internal(rb_enc_from_encoding(rb_utf8_encoding()));
    rb_enc_set_default_external(rb_enc_from_encoding(rb_utf8_encoding()));
#else
    ruby_init();
    rb_eval_string("$KCODE='U'");
#ifdef __WIN32__
    if (!conf.winConsole) {
        VALUE iostr = rb_str_new2("NUL");
        // Sysinit isn't a thing yet, so send io to /dev/null instead
        rb_funcall(rb_gv_get("$stderr"), rb_intern("reopen"), 1, iostr);
        rb_funcall(rb_gv_get("$stdout"), rb_intern("reopen"), 1, iostr);
    }
#endif
#endif
    
    topSelf = rgssVer == 1 ? Qnil : rb_eval_string("self");
    
    VALUE rbArgv;
#if RAPI_FULL <= 187
    rbArgv = rb_argv;
#else
    rbArgv = rb_get_argv();
#endif
    for (const auto &str : conf.launchArgs)
        rb_ary_push(rbArgv, rb_utf8_str_new_cstr(str.c_str()));
    
    // Duplicates get pushed for some reason
    rb_funcall(rbArgv, rb_intern("uniq!"), 0);
    
    VALUE lpaths = rb_gv_get(":");
    rb_ary_clear(lpaths);
    
    if (!conf.rubyLoadpaths.empty()) {
        /* Setup custom load paths */
        for (size_t i = 0; i < conf.rubyLoadpaths.size(); ++i) {
            std::string &path = conf.rubyLoadpaths[i];
            
            VALUE pathv = rb_str_new(path.c_str(), path.size());
            rb_ary_push(lpaths, pathv);
        }
    }
#if defined(MKXPZ_BUILD_XCODE)
    std::string resPath = mkxp_fs::getResourcePath();
    if (RAPI_MAJOR >= 2) {
        resPath += "/Ruby/" + std::to_string(RAPI_MAJOR) + "." + std::to_string(RAPI_MINOR) + ".0";
    } else {
        // Legacy Ruby builds reuse the normalized Xcode resource layout.
        resPath += "/Ruby/3.1.0";
    }
    rb_ary_push(lpaths, rb_str_new(resPath.c_str(), resPath.size()));
#endif
#ifndef WORKDIR_CURRENT
    if (conf.rubyLoadpaths.empty()) {
        rb_ary_push(lpaths, rb_utf8_str_new_cstr(mkxp_fs::getCurrentDirectory().c_str()));
    }
#endif
#ifdef __APPLE__
    Debug() << "RPGMR_HELPER_CAPABILITY realidea_audio_utilities_byte_index_v1";
    Debug() << "RPGMR_HELPER_CAPABILITY realidea_audio_utilities_byte_read_v2";
    Debug() << "RPGMR_HELPER_CAPABILITY realidea_optional_attribute_rescue_v1";
    Debug() << "RPGMR_HELPER_CAPABILITY realidea_file_mixin_byte_readers_v1";

    /* A Windows-only discord.so cannot be loaded on Apple platforms. Install
     * the API-compatible offline surface before game scripts call
     * `require "discord"`; the launcher exposes the service as unavailable
     * instead of letting the game's loader thread fail. */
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
         * closed as in certified-offline sessions, as on iOS. */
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
    
    RbData rbData;
    shState->setBindingData(&rbData);
    rbData.initializeRubyObjects();
    BacktraceData btData;
    
    mriBindingInit();
    
    std::string &customScript = conf.customScript;
    if (!customScript.empty())
        runCustomScript(customScript);
    else
        runRMXPScripts(btData);
    
#if RAPI_FULL > 187
    VALUE exc = rb_errinfo();
#else
    VALUE exc = rb_gv_get("$!");
#endif
    if (!NIL_P(exc) && !rb_obj_is_kind_of(exc, rb_eSystemExit))
        showExc(exc, btData);
    
    ruby_cleanup(0);
    
    shState->rtData().rqTermAck.set();
}

static void mriBindingTerminate() { throw Exception(Exception::SystemExit, " "); }

static void mriBindingReset() { throw Exception(Exception::Reset, " "); }
