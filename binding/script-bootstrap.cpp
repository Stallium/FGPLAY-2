/*
 ** script-bootstrap.cpp
 **
 ** Loads engine-bundled preload/postload Ruby scripts in a fixed
 ** order. See script-bootstrap.h.
 */

#include "script-bootstrap.h"

#include "config.h"
#include "sharedstate.h"
#include "eventthread.h"
#include "app_bridge.h"
#include "binding-util.h"
#include "script-evaluation.h"
#include "exception-report.h"

#include "util/debugwriter.h"
#include "util/sdl-util.h"
#include "util/util.h"
#include "filesystem/filesystem.h"

#include <string>
#include <vector>
#include <cstring>
#include <cstdlib>

extern "C" {
#include <ruby.h>
}

namespace mkxp {
namespace ScriptBootstrap {

static VALUE g_topSelf = Qnil;

void setEvalReceiver(void *self) {
    g_topSelf = (VALUE)self;
    rb_gc_register_address(&g_topSelf);
}

void evalRubyString(void *string, void *filename, int *state) {
    RPGMRRubyScriptEvaluation::values(g_topSelf, (VALUE)string,
                                      (VALUE)filename, state);
}

void evalRubyStringNamed(void *string, const char *filename, int *state) {
    RPGMRRubyScriptEvaluation::named(g_topSelf, (VALUE)string, filename,
        std::strlen(filename), rb_utf8_str_new, state);
}

void evalRubySource(const std::string &source, const char *filename, int *state) {
    RPGMRRubyScriptEvaluation::bytes(g_topSelf, source.data(), source.size(),
        filename, std::strlen(filename), mkxp_str_new, state);
}

// Generic recipes are prepared automatically from the game's content:
//   generic_xp_*          plain RGSS: platform, Win32 and text-input adapters.
//   generic_essentials_*  any Pokémon Essentials game: the same generic
//                         Essentials adapters certified games use, without
//                         their game-specific rewrites (those check exact
//                         profile names and stay inactive).
static bool isGenericProfile(const char *profile) {
    return profile && std::strncmp(profile, "generic_", 8) == 0;
}

static bool isGenericCoreProfile(const char *profile) {
    return profile && std::strncmp(profile, "generic_xp_", 11) == 0;
}

static bool isRequiredCompatibilityScript(const char *name) {
    const char *profile = std::getenv("MKXPZ_CERTIFIED_RUNTIME_PROFILE");
    if (!profile || !*profile)
        return false;
    // A generic game must not fail to start because an optional Essentials
    // adapter does not fit its fork; only the platform contract is required.
    if (isGenericProfile(profile))
        return std::strcmp(name, "platform_compat") == 0 ||
               std::strcmp(name, "win32_wrap") == 0 ||
               std::strcmp(name, "mkxp_wrap") == 0 ||
               std::strcmp(name, "portable_script_loader") == 0 ||
               std::strcmp(name, "text_input_compat") == 0;
    // These supply the platform and input/graphics contract of every admitted
    // Pokémon profile. Optional online hooks remain best effort.
    const char *required[] = {"platform_compat", "pokemon_compat", "win32_wrap",
                              "mkxp_wrap", "portable_script_loader", "pokemon_input", "text_input_compat", "pokemon_graphics_compat"};
    for (const char *candidate : required)
        if (std::strcmp(name, candidate) == 0)
            return true;
    return false;
}

static void runBundledScript(const char *subdir, const char *name, const char *logTag) {
    const VALUE previousError = RPGMRRubyExceptionReport::pendingError();
    std::string failure;
    mkxp_debugLog(logTag, "script-bootstrap.cpp",
                  (std::string("loading ") + name).c_str());
    try {
        std::string script = mkxp_fs::contentsOfAssetAsString(
            (std::string(subdir) + "/" + name).c_str(), "rb");
        if (script.empty()) {
            failure = std::string("EMPTY content for ") + name;
        } else {
        int state = 0;
        RPGMRRubyScriptEvaluation::bytes(
            g_topSelf, script.data(), script.size(), name, std::strlen(name),
            rb_utf8_str_new, &state);
        if (state) {
            failure = std::string("FAILED ") + name + ": " +
                RPGMRRubyExceptionReport::summary(
                    RPGMRRubyExceptionReport::pendingError(), state);
            Debug() << "Error in engine" << subdir << name;
        } else {
            mkxp_debugLog(logTag, "script-bootstrap.cpp",
                          (std::string("OK ") + name).c_str());
        }
        }
    } catch (...) {
        failure = std::string("CXX EXC ") + name;
        Debug() << "Failed to load engine" << subdir << name;
    }
    // Optional hooks must not overwrite an exception already being handled by
    // their caller. A required failure is converted at the native boundary.
    RPGMRRubyExceptionReport::restoreError(previousError);
    if (!failure.empty()) {
        mkxp_debugLog(logTag, "script-bootstrap.cpp", failure.c_str());
        if (isRequiredCompatibilityScript(name)) {
            mkxp_debugLog("REQUIRED_PATCH_FAILED", "script-bootstrap.cpp", failure.c_str());
            // Use the existing native failure boundary; do not enter Main with
            // half-installed compatibility and later advertise a healthy game.
            throw Exception(Exception::MKXPError,
                            "Required compatibility script failed (%s): %s",
                            name, failure.c_str());
        }
    }
}

void loadEnginePreloads() {
    const char *profile = std::getenv("MKXPZ_CERTIFIED_RUNTIME_PROFILE");
    const bool genericXP = isGenericCoreProfile(profile);
    const bool generic = isGenericProfile(profile);
    const char *enginePreloads[] = {
        "platform_compat",
        "fgplay_asset_tolerance",
        "realidea_warning_policy",
        "pokemon_compat",
        "win32_wrap",
#if RUBY_API_VERSION_MAJOR > 1 || \
    (RUBY_API_VERSION_MAJOR == 1 && RUBY_API_VERSION_MINOR >= 9)
        "win32_wrap_encoding",
#endif
        "mkxp_wrap",
        "portable_script_loader",
        "http_compat",
        nullptr
    };

    for (int p = 0; enginePreloads[p]; ++p) {
        if (genericXP && std::strcmp(enginePreloads[p], "pokemon_compat") == 0)
            continue;
        if (generic && std::strcmp(enginePreloads[p], "realidea_warning_policy") == 0)
            continue;
        runBundledScript("Preload", enginePreloads[p], "PRELOAD");
    }
}

static int runConfigScriptFromDisk(const std::string &filename) {
    std::string scriptData;
    if (!readFileSDL(filename.c_str(), scriptData)) {
        // Explicitly configured dependencies are required. Report through the
        // normal Ruby error path, without displaying twice or entering Main.
        return RPGMRRubyScriptEvaluation::missingFile(filename.c_str());
    }
    int state = 0;
    RPGMRRubyScriptEvaluation::bytes(
        g_topSelf, scriptData.data(), scriptData.size(),
        filename.data(), filename.size(), mkxp_str_new, &state);
    return state;
}

int runConfigScript(const std::string &path) {
    return runConfigScriptFromDisk(path);
}

int loadConfigPreloadScripts(const Config &conf) {
    for (std::vector<std::string>::const_iterator i = conf.preloadScripts.begin();
         i != conf.preloadScripts.end(); ++i)
    {
        if (shState->rtData().rqTerm)
            break;
        const int state = runConfigScriptFromDisk(*i);
        if (state)
            return state;
    }
    return 0;
}

int loadConfigPostloadScripts(const Config &conf) {
    for (std::vector<std::string>::const_iterator i = conf.postloadScripts.begin();
         i != conf.postloadScripts.end(); ++i)
    {
        if (shState->rtData().rqTerm)
            break;
        const int state = runConfigScriptFromDisk(*i);
        if (state)
            return state;
    }
    return 0;
}

void loadEnginePostloadsBeforeMain() {
    if (!mkxp_getPostloadEnabled())
        return;

    const char *profile = std::getenv("MKXPZ_CERTIFIED_RUNTIME_PROFILE");
    if (isGenericCoreProfile(profile)) {
        // A generic XP project has no evidence for Pokemon-specific semantic
        // rewrites. Native RGSS bindings and platform adapters remain active.
        runBundledScript("Postload", "rgss_plugin_stubs", "POSTLOAD");
        runBundledScript("Postload", "text_input_compat", "POSTLOAD");
        // Pseudo-3D map scripts are plain RGSS1; the bridge stays inert
        // unless the game defines their contract.
        runBundledScript("Postload", "perspective_map_bridge", "POSTLOAD");
        return;
    }

    const char *enginePostloads[] = {
        "rgss_plugin_stubs",
        "pokemon_input",
        "text_input_compat",
        "realidea_legacy_proc_return",
        "pokemon_online_stubs",
        "pokemon_tilemap_fix",
        "pokemon_native_tilemap",
        "pokemon_graphics_compat",
        "nilclass_safe_stubs",
        "pokemon_windowskin_fix",
        "perspective_map_bridge",
        nullptr
    };

    for (int p = 0; enginePostloads[p]; ++p)
        runBundledScript("Postload", enginePostloads[p], "POSTLOAD");
}

} // namespace ScriptBootstrap
} // namespace mkxp
