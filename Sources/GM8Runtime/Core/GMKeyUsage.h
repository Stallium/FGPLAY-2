// FGplay GameMaker 8 runtime — which keys a game reads, without running it.
#pragma once

#include <map>
#include <string>

namespace gm8 {

struct KeyUsageReport {
    /// GameMaker virtual key code → times the game checks it: keyboard
    /// events, keyboard_check*(…) calls, drag-and-drop key conditions.
    std::map<int, int> checks;
    /// GameMaker virtual key code → bare mentions (vk_*, ord("X")), usually a
    /// configurable key kept in a variable, or a key-setup screen.
    std::map<int, int> mentions;
    /// The game's own key table: variables named after a key job
    /// (`key_ex_correr = ord('X')`) → virtual key code, only those the
    /// game's code goes on to read.
    std::map<std::string, int> namedKeys;
    bool escapeClosesGame = true;
    bool f4TogglesFullscreen = true;
    bool usesMouse = false;
};

/// Loads the executable's data (no game loop, no assets decoded) and counts
/// the keys its objects, scripts, timelines and rooms refer to.
bool analyzeKeyUsage(const std::string& exePath, KeyUsageReport& out, std::string& error);

}  // namespace gm8
