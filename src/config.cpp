//
//  config.cpp
//  Player
//
//  Created by ゾロアーク on 11/21/20.
//

#include "config.h"
#include <SDL_filesystem.h>
#include <assert.h>
#include <cctype>
#include <dirent.h>

#include <stdint.h>
#include <vector>

#include "filesystem/filesystem.h"
#include "util/exception.h"
#include "util/debugwriter.h"
#include "util/sdl-util.h"
#include "util/util.h"

#include "util/json5pp.hpp"

#include "util/iniconfig.h"
#include "util/encoding.h"

#include "system/system.h"
#include "savepath-override.h"


namespace json = json5pp;

std::string prefPath(const char *org, const char *app) {
    char *path = SDL_GetPrefPath(org, app);
    if (!path)
        return std::string("");
    std::string ret(path);
    SDL_free(path);
    return ret;
}

void fillStringVec(json::value &item, std::vector<std::string> &vector) {
    if (!item.is_array()) {
        if (item.is_string()) {
            vector.push_back(item.as_string());
        }
        return;
    }
    auto &array = item.as_array();
    for (size_t i = 0; i < array.size(); i++) {
        if (!array[i].is_string())
            continue;
        
        vector.push_back(array[i].as_string());
    }
}

bool copyObject(json::value &dest, json::value &src, const char *objectName = "") {
    assert(dest.is_object());
    if (src.is_null())
        return false;
    
    if (!src.is_object())
        return false;
    
    auto &srcVec = src.as_object();
    auto &destVec = dest.as_object();
    
    for (auto it : srcVec) {
        // Specifically processs this object later.
        if (it.second.is_object() && destVec[it.first].is_object())
            continue;
        
        if ((it.second.is_array() && destVec[it.first].is_array())    ||
            (it.second.is_number() && destVec[it.first].is_number())  ||
            (it.second.is_string() && destVec[it.first].is_string())  ||
            (it.second.is_boolean() && destVec[it.first].is_boolean()) ||
            (destVec[it.first].is_null()))
        {
            destVec[it.first] = it.second;
        }
        else {
            Debug() << "Invalid variable in configuration:" << objectName << it.first;
        }
    }
    return true;
}

bool getEnvironmentBool(const char *env, bool defaultValue) {
    const char *e = SDL_getenv(env);
    if (!e)
        return defaultValue;
    
    if (!strcmp(e, "0"))
        return false;
    else if (!strcmp(e, "1"))
        return true;
    
    return defaultValue;
}

json::value readConfFile(const char *path) {
    
    json::value ret(0);
    if (!mkxp_fs::fileExists(path)) {
        return json::object({});
    }
    
    try {
        std::string cfg = mkxp_fs::contentsOfFileAsString(path);

        try {
            ret = json::parse5(cfg);
            Debug() << "Parsed configuration as UTF-8 without transcoding:" << path;
        }
        catch (const std::exception &) {
            ret = json::parse5(Encoding::convertString(cfg));
            Debug() << "Parsed configuration after transcoding to UTF-8:" << path;
        }
    }
    catch (const std::exception &e) {
        Debug() << "Failed to parse" << path << ":" << e.what();
    }
    catch (const Exception &e) {
        Debug() << "Failed to parse" << path << ":" << "Unknown encoding";
    }
    
    if (!ret.is_object())
        ret = json::object({});
    
    return ret;
}

#define CONF_FILE "mkxp.json"
#define CONF_PATH_ENV "MKXPZ_CONFIG_PATH"

static std::string resolvePrimaryConfigPath() {
    const char *envPath = SDL_getenv(CONF_PATH_ENV);
    if (envPath && envPath[0])
        return std::string(envPath);
    
    return std::string(CONF_FILE);
}

Config::Config() {}

void Config::read(int argc, char *argv[]) {
    auto optsJ = json::object({
        {"rgssVersion", 0},
        {"debugMode", false},
        {"displayFPS", false},
        {"printFPS", false},
        {"winResizable", true},
        {"fullscreen", false},
        {"fixedAspectRatio", true},
        {"smoothScaling", 0},
        {"smoothScalingDown", 0},
        {"bitmapSmoothScaling", 0},
        {"bitmapSmoothScalingDown", 0},
        {"smoothScalingMipmaps", false},
        {"bicubicSharpness", 100},
#ifdef MKXPZ_SSL
        {"xbrzScalingFactor", 1.},
#endif
        {"enableHires", false},
        {"textureScalingFactor", 1.},
        {"framebufferScalingFactor", 1.},
        {"atlasScalingFactor", 1.},
        {"vsync", false},
        {"defScreenW", 0},
        {"defScreenH", 0},
        {"gameScreenW", 0},
        {"gameScreenH", 0},
        {"windowScale", 1},
        {"windowTitle", ""},
        {"fixedFramerate", 0},
        {"frameSkip", false},
        {"syncToRefreshrate", false},
        {"solidFonts", json::array({})},
#if defined(__APPLE__) && defined(__aarch64__)
        {"preferMetalRenderer", true},
#else
        {"preferMetalRenderer", false},
#endif
        {"subImageFix", false},
#ifdef __WIN32__
        {"enableBlitting", false},
#else
        {"enableBlitting", true},
#endif
        {"largeBitmapRegion32", false},
        {"integerScalingActive", false},
        {"integerScalingLastMile", true},
        {"maxTextureSize", 0},
        {"gameFolder", ""},
        {"anyAltToggleFS", false},
        {"enableReset", true},
        {"enableSettings", true},
        {"allowSymlinks", true},
        {"dataPathOrg", ""},
        {"dataPathApp", ""},
        {"iconPath", ""},
        {"execName", "Game"},
        {"midiSoundFont", ""},
        {"midiChorus", false},
        {"midiReverb", false},
        {"SESourceCount", 6},
        {"BGMTrackCount", 1},
        {"customScript", ""},
        {"pathCache", true},
        {"useScriptNames", true},
        {"preloadScript", json::array({})},
        {"postloadScript", json::array({})},
        {"RTP", json::array({})},
        {"patches", json::array({})},
        {"fontSub", json::array({})},
        {"fontScale", 0.0f},
        {"fontKerning", true},
        {"fontHinting", 3}, // TTF_HINTING_NONE
        {"fontHeightReporting", 0},
        {"fontOutlineCrop", true},
        {"rubyLoadpath", json::array({})},
        {"JITEnable", false},
        {"JITVerboseLevel", 0},
        {"JITMaxCache", 100},
        {"JITMinCalls", 10000},
        {"YJITEnable", false},
        {"dumpAtlas", false},
        {"bindingNames", json::object({
            {"a", "A"},
            {"b", "B"},
            {"c", "C"},
            {"x", "X"},
            {"y", "Y"},
            {"z", "Z"},
            {"l", "L"},
            {"r", "R"}
        })}
    });
    
    auto &opts = optsJ.as_object();
    
#define GUARD(exp) \
try { exp } catch (...) {}
    
    editor.debug = false;
    editor.battleTest = false;
    
    if (argc > 1) {
        if (!strcmp(argv[1], "debug") || !strcmp(argv[1], "test"))
            editor.debug = true;
        else if (!strcmp(argv[1], "btest"))
            editor.battleTest = true;
        
        for (int i = 1; i < argc; i++) {
            if (strcmp(argv[i], "debug"))
                launchArgs.push_back(argv[i]);
        }
    }
    
    configSourcePath = resolvePrimaryConfigPath();
    Debug() << "Loading configuration from" << configSourcePath;
    if (!mkxp_fs::fileExists(configSourcePath.c_str()))
        Debug() << "Configuration source not found:" << configSourcePath;
    json::value baseConf = readConfFile(configSourcePath.c_str());
    copyObject(optsJ, baseConf);
    copyObject(opts["bindingNames"], baseConf.as_object()["bindingNames"], "bindingNames .");
    
#define SET_OPT_CUSTOMKEY(var, key, type) GUARD(var = opts[#key].as_##type();)
#define SET_OPT(var, type) SET_OPT_CUSTOMKEY(var, var, type)
#define SET_STRINGOPT(var, key) GUARD(var = std::string(opts[#key].as_string());)
    
    SET_STRINGOPT(gameFolder, gameFolder);
    SET_STRINGOPT(dataPathOrg, dataPathOrg);
    SET_STRINGOPT(dataPathApp, dataPathApp);
    SET_STRINGOPT(iconPath, iconPath);
    SET_STRINGOPT(execName, execName);
    SET_OPT(allowSymlinks, boolean);
    SET_OPT(pathCache, boolean);
    SET_OPT_CUSTOMKEY(jit.enabled, JITEnable, boolean);
    SET_OPT_CUSTOMKEY(jit.verboseLevel, JITVerboseLevel, integer);
    SET_OPT_CUSTOMKEY(jit.maxCache, JITMaxCache, integer);
    SET_OPT_CUSTOMKEY(jit.minCalls, JITMinCalls, integer);
    SET_OPT_CUSTOMKEY(yjit.enabled, YJITEnable, boolean);
    SET_OPT(rgssVersion, integer);
    SET_OPT(defScreenW, integer);
    SET_OPT(defScreenH, integer);
    SET_OPT(gameScreenW, integer);
    SET_OPT(gameScreenH, integer);
    SET_OPT(windowScale, integer);

    /* A primary launch overlay may pin the initial RGSS framebuffer. Keep
     * that pair authoritative over a stale per-user mkxp.json loaded below;
     * otherwise a previous run can silently reintroduce viewport scaling. */
    const int primaryGameScreenW = gameScreenW;
    const int primaryGameScreenH = gameScreenH;
    
    // Take a break real quick and witch to set game folder and read the game's ini
    if (!gameFolder.empty() && !mkxp_fs::setCurrentDirectory(gameFolder.c_str())) {
        throw Exception(Exception::MKXPError, "Unable to switch into gameFolder %s", gameFolder.c_str());
    }
    if (!gameFolder.empty())
        Debug() << "Game folder resolved to" << mkxp_fs::getCurrentDirectory();
    
    readGameINI();
    
    // Now check for an extra mkxp.conf in the user's save directory and merge anything else from that
    userConfPath = mkxp_fs::normalizePath(std::string(customDataPath + "/" CONF_FILE).c_str(), 0, 1);
    json::value userConf = readConfFile(userConfPath.c_str());
    copyObject(optsJ, userConf);
    
    // now RESUME
    
    SET_OPT(debugMode, boolean);
    SET_OPT(displayFPS, boolean);
    SET_OPT(printFPS, boolean);
    SET_OPT(fullscreen, boolean);
    SET_OPT(fixedAspectRatio, boolean);
    SET_OPT(smoothScaling, integer);
    SET_OPT(smoothScalingDown, integer);
    SET_OPT(bitmapSmoothScaling, integer);
    SET_OPT(bitmapSmoothScalingDown, integer);
    SET_OPT(smoothScalingMipmaps, boolean);
    SET_OPT(bicubicSharpness, integer);
#ifdef MKXPZ_SSL
    SET_OPT(xbrzScalingFactor, integer);
#endif
    SET_OPT(enableHires, boolean);
    SET_OPT(textureScalingFactor, number);
    SET_OPT(framebufferScalingFactor, number);
    SET_OPT(atlasScalingFactor, number);
    SET_OPT(winResizable, boolean);
    SET_OPT(gameScreenW, integer);
    SET_OPT(gameScreenH, integer);
    if (primaryGameScreenW > 0 && primaryGameScreenH > 0) {
        gameScreenW = primaryGameScreenW;
        gameScreenH = primaryGameScreenH;
    }
    SET_OPT(windowScale, integer);
    SET_OPT(vsync, boolean);
    SET_STRINGOPT(windowTitle, windowTitle);
    windowTitle = Encoding::normalizeUTF8ForDisplay(windowTitle);
    SET_OPT(fixedFramerate, integer);
    SET_OPT(frameSkip, boolean);
    SET_OPT(syncToRefreshrate, boolean);
    fillStringVec(opts["solidFonts"], solidFonts);
    for (std::string & solidFont : solidFonts)
        std::transform(solidFont.begin(), solidFont.end(), solidFont.begin(),
            [](unsigned char c) { return std::tolower(c); });
#ifdef __APPLE__
    SET_OPT(preferMetalRenderer, boolean);
#endif
    SET_OPT(subImageFix, boolean);
    SET_OPT(enableBlitting, boolean);
    SET_OPT(largeBitmapRegion32, boolean);
    SET_OPT_CUSTOMKEY(integerScaling.active, integerScalingActive, boolean);
    SET_OPT_CUSTOMKEY(integerScaling.lastMileScaling, integerScalingLastMile, boolean);
    SET_OPT(maxTextureSize, integer);
    SET_OPT(anyAltToggleFS, boolean);
    SET_OPT(enableReset, boolean);
    SET_OPT(enableSettings, boolean);
    SET_STRINGOPT(midi.soundFont, midiSoundFont);
    SET_OPT_CUSTOMKEY(midi.chorus, midiChorus, boolean);
    SET_OPT_CUSTOMKEY(midi.reverb, midiReverb, boolean);
    SET_OPT_CUSTOMKEY(SE.sourceCount, SESourceCount, integer);
    SET_OPT_CUSTOMKEY(BGM.trackCount, BGMTrackCount, integer);
    SET_STRINGOPT(customScript, customScript);
    SET_OPT(useScriptNames, boolean);
    SET_OPT(dumpAtlas, boolean);
    
    fillStringVec(opts["preloadScript"], preloadScripts);
    fillStringVec(opts["postloadScript"], postloadScripts);
    fillStringVec(opts["RTP"], rtps);
    fillStringVec(opts["patches"], patches);
    fillStringVec(opts["fontSub"], fontSubs);
    for (std::string & fontSub : fontSubs)
        std::transform(fontSub.begin(), fontSub.end(), fontSub.begin(),
            [](unsigned char c) { return std::tolower(c); });
    SET_OPT(fontScale, number);
    SET_OPT(fontKerning, boolean);
    SET_OPT(fontHinting, integer);
    SET_OPT(fontHeightReporting, integer);
    SET_OPT(fontOutlineCrop, boolean);
    fillStringVec(opts["rubyLoadpath"], rubyLoadpaths);
#ifdef __APPLE__
    /* Some modern RGSS projects bundle the Ruby standard library and pure
     * gems next to the game executable (Rejuvenation is one example). The
     * Windows launcher injects these paths before mkxp-z starts; reproduce
     * that contract on Apple platforms without hard-coding a game title. */
    const std::string appleGameRoot = mkxp_fs::getCurrentDirectory();
    const auto appendAppleRubyLoadpath = [this](const std::string &path) {
        if (std::find(rubyLoadpaths.begin(), rubyLoadpaths.end(), path) == rubyLoadpaths.end())
            rubyLoadpaths.push_back(path);
    };
    const bool hasBundledStdlib = mkxp_fs::fileExists("stdlib/net/http.rb");
    const bool hasBundledGems = mkxp_fs::fileExists("gems/zip.rb");
    if (hasBundledStdlib || hasBundledGems)
        appendAppleRubyLoadpath(appleGameRoot);
    if (hasBundledStdlib)
        appendAppleRubyLoadpath(appleGameRoot + "/stdlib");
    if (hasBundledGems)
        appendAppleRubyLoadpath(appleGameRoot + "/gems");
#endif
    
    auto &bnames = opts["bindingNames"].as_object();
    
#define BINDING_NAME(btn) kbActionNames.btn = bnames[#btn].as_string()
    BINDING_NAME(a);
    BINDING_NAME(b);
    BINDING_NAME(c);
    BINDING_NAME(x);
    BINDING_NAME(y);
    BINDING_NAME(z);
    BINDING_NAME(l);
    BINDING_NAME(r);
    
    rgssVersion = clamp(rgssVersion, 0, 3);
    SE.sourceCount = clamp(SE.sourceCount, 1, 64);
    BGM.trackCount = clamp(BGM.trackCount, 1, 16);
    
    // Determine whether to open a console window on... Windows
    winConsole = getEnvironmentBool("MKXPZ_WINDOWS_CONSOLE", editor.debug);
    
#ifdef __APPLE__
    // Determine whether to use the Metal renderer on macOS
    // Environment variable takes priority over the json setting
    preferMetalRenderer = isMetalSupported() && getEnvironmentBool("MKXPZ_MACOS_METAL", preferMetalRenderer);
#endif
    
    // Determine whether to allow manual selection of a game folder on startup
    // Only works on macOS atm, mainly used to test games located outside of the bundle.
    // The config is re-read after the window is already created, so some entries
    // may not take effect
    manualFolderSelect = getEnvironmentBool("MKXPZ_FOLDER_SELECT", false);
    
    raw = optsJ;
}

static void setupScreenSize(Config &conf) {
    if (conf.defScreenW <= 0)
        conf.defScreenW = (conf.rgssVersion == 1 ? 640 : 544);
    
    if (conf.defScreenH <= 0)
        conf.defScreenH = (conf.rgssVersion == 1 ? 480 : 416);
    if (conf.windowScale <= 0)
        conf.windowScale = 1;
}

bool Config::fontIsSolid(const char *fontName) const {
    for (std::string solidfont : solidFonts)
        if (!strcmp(solidfont.c_str(), fontName)) return true;
    
    return false;
}

void Config::readGameINI() {
    if (!customScript.empty()) {
        game.title = customScript.c_str();
        
        if (rgssVersion == 0)
            rgssVersion = 1;
        
        setupScreenSize(*this);
        
        return;
    }
    
    std::string iniFileName(execName + ".ini");
    auto tryLoadIni = [&](const std::string &path, bool requireGameKeys) -> bool {
        SDLRWStream iniFile(path.c_str(), "r");
        if (!iniFile)
            return false;
        INIConfiguration ic;
        if (!ic.load(iniFile.stream()))
            return false;
        std::string title, scripts, library;
        GUARD(title = ic.getStringProperty("Game", "Title"););
        GUARD(scripts = ic.getStringProperty("Game", "Scripts"););
        GUARD(library = ic.getStringProperty("Game", "Library"););
        strReplace(scripts, '\\', '/');
        if (requireGameKeys && (scripts.empty() || library.empty()))
            return false;
        game.title = title;
        game.scripts = scripts;
        return true;
    };

    bool iniLoaded = tryLoadIni(iniFileName, false);
    if (!iniLoaded || game.scripts.empty()) {
        DIR *directory = opendir(".");
        if (directory) {
            while (struct dirent *entry = readdir(directory)) {
                std::string name(entry->d_name);
                if (name.size() < 5 || name == iniFileName)
                    continue;
                std::string suffix = name.substr(name.size() - 4);
                for (size_t index = 0; index < suffix.size(); ++index)
                    suffix[index] = static_cast<char>(std::tolower(static_cast<unsigned char>(suffix[index])));
                if (suffix != ".ini" || !tryLoadIni(name, true))
                    continue;
                iniFileName = name;
                execName = name.substr(0, name.size() - 4);
                iniLoaded = true;
                Debug() << "Using alternate game INI:" << name << "execName=" << execName;
                break;
            }
            closedir(directory);
        }
    }
    gameINIPath = mkxp_fs::normalizePath(iniFileName.c_str(), 0, 1);
    Debug() << "Reading game INI from" << gameINIPath;
    if (!iniLoaded)
        Debug() << "Could not read a usable game INI";
    else if (game.scripts.empty())
        Debug() << gameINIPath + ": Could not find Game.Scripts";
    else
        Debug() << gameINIPath + ": Game.Scripts=" + game.scripts;
    
    bool convSuccess = false;
    try {
        game.title = Encoding::convertString(game.title);
        game.title = Encoding::normalizeUTF8ForDisplay(game.title);
        convSuccess = true;
    }
    catch (const Exception &e) {
        Debug() << gameINIPath + ": Could not determine encoding of Game.Title";
    }
    
    if (game.title.empty() || !convSuccess)
        game.title = "mkxp-z";
    
    if (dataPathOrg.empty())
        dataPathOrg = ".";
    
    if (dataPathApp.empty())
        dataPathApp = game.title;
    
    const mkxp_config::SaveRootOverride saveRootOverride =
        mkxp_config::resolveSaveRootOverride(SDL_getenv("MKXPZ_SAVE_ROOT"));
    if (saveRootOverride.present) {
        if (!saveRootOverride.valid) {
            throw Exception(
                Exception::MKXPError,
                "Invalid MKXPZ_SAVE_ROOT: %s",
                saveRootOverride.error.c_str()
            );
        }
        customDataPath = mkxp_fs::normalizePath(saveRootOverride.normalized.c_str(), 0, 1);
        Debug() << "Using explicit MKXPZ_SAVE_ROOT" << customDataPath;
    } else {
        customDataPath = mkxp_fs::normalizePath(prefPath(dataPathOrg.c_str(), dataPathApp.c_str()).c_str(), 0, 1);
    }
    
    if (rgssVersion == 0) {
        /* Try to guess RGSS version based on Data/Scripts extension */
        rgssVersion = 1;
        
        if (!game.scripts.empty()) {
            const char *p = &game.scripts[game.scripts.size()];
            const char *head = &game.scripts[0];
            
            while (--p != head)
                if (*p == '.')
                    break;
            
            if (!strcmp(p, ".rvdata"))
                rgssVersion = 2;
            else if (!strcmp(p, ".rvdata2"))
                rgssVersion = 3;
        }
    }
    
    if (!game.scripts.empty()) {
        std::string scriptsPath = mkxp_fs::normalizePath(game.scripts.c_str(), 0, 1);
        Debug() << "Resolved scripts path:" << scriptsPath;
        if (!mkxp_fs::fileExists(scriptsPath.c_str()))
            Debug() << "Resolved scripts path missing:" << scriptsPath;
    }
    
    setupScreenSize(*this);
}
