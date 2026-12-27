//
//  system.h
//  Player
//
//  Created by ゾロアーク on 11/22/20.
//

#ifndef system_h
#define system_h

#include <string>

#define MKXPZ_PLATFORM_WINDOWS 0
#define MKXPZ_PLATFORM_MACOS 1
#define MKXPZ_PLATFORM_LINUX 2

#ifdef __WIN32__
#define MKXPZ_PLATFORM MKXPZ_PLATFORM_WINDOWS
#elif defined __APPLE__
#define MKXPZ_PLATFORM MKXPZ_PLATFORM_MACOS
#elif defined __linux__
#define MKXPZ_PLATFORM MKXPZ_PLATFORM_LINUX
#else
#error "Can't identify platform."
#endif

namespace systemImpl {
enum WineHostType {
    Windows,
    Linux,
    Mac
};
std::string getSystemLanguage();
std::string getUserName();
int getScalingFactor();
void speakText(const std::string &text, bool interrupt);
void stopSpeaking();

bool isWine();
bool isRosetta();
WineHostType getRealHostType();
}

#ifdef MKXPZ_BUILD_XCODE
std::string getPlistValue(const char *key);
/* Every game runs in the same helper app, so a game that crashed would make
 * macOS ask "reopen windows?" before the next one: a hidden modal that keeps
 * the event thread, and with it the game, waiting. Call before SDL_Init. */
void disableWindowRestoration();
void openSettingsWindow();
bool isMetalSupported();
void focusMainWindow();
void configurePerformanceHUD(bool enabled, const char *mode, const char *position,
                             double opacity, double interval);
void updatePerformanceHUD(int fps, int targetFPS, double runtimeSeconds,
                          int logicalWidth, int logicalHeight,
                          const char *renderer, int rgssVersion,
                          const char *controllerName);
void closePerformanceHUD();
#endif

namespace mkxp_sys = systemImpl;

#endif /* system_h */
