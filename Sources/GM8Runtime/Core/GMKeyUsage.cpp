// FGplay GameMaker 8 runtime — which keys a game reads, without running it.
//
// Object keyboard / key press / key release events name their key directly.
// GML code is scanned for keyboard_check*(…) calls (checks) and for vk_*
// constants and ord("X") literals elsewhere (mentions: usually a configurable
// key kept in a variable, or a key-setup screen listing every key).
#include "GMKeyUsage.h"

#include <cctype>
#include <cstdlib>
#include <cstring>
#include <unordered_map>

#include "GMData.h"

namespace gm8 {
namespace {

const std::unordered_map<std::string, int>& keyConstants() {
    static const std::unordered_map<std::string, int> table = {
        {"vk_backspace", 8}, {"vk_tab", 9}, {"vk_return", 13}, {"vk_enter", 13}, {"vk_shift", 16},
        {"vk_control", 17}, {"vk_alt", 18}, {"vk_pause", 19}, {"vk_escape", 27}, {"vk_space", 32},
        {"vk_pageup", 33}, {"vk_pagedown", 34}, {"vk_end", 35}, {"vk_home", 36}, {"vk_left", 37},
        {"vk_up", 38}, {"vk_right", 39}, {"vk_down", 40}, {"vk_insert", 45}, {"vk_delete", 46},
        {"vk_numpad0", 96}, {"vk_numpad1", 97}, {"vk_numpad2", 98}, {"vk_numpad3", 99},
        {"vk_numpad4", 100}, {"vk_numpad5", 101}, {"vk_numpad6", 102}, {"vk_numpad7", 103},
        {"vk_numpad8", 104}, {"vk_numpad9", 105}, {"vk_multiply", 106}, {"vk_add", 107},
        {"vk_subtract", 109}, {"vk_decimal", 110}, {"vk_divide", 111}, {"vk_f1", 112}, {"vk_f2", 113},
        {"vk_f3", 114}, {"vk_f4", 115}, {"vk_f5", 116}, {"vk_f6", 117}, {"vk_f7", 118}, {"vk_f8", 119},
        {"vk_f9", 120}, {"vk_f10", 121}, {"vk_f11", 122}, {"vk_f12", 123}, {"vk_lshift", 160},
        {"vk_rshift", 161}, {"vk_lcontrol", 162}, {"vk_rcontrol", 163}, {"vk_lalt", 164}, {"vk_ralt", 165},
    };
    return table;
}

bool isIdentifierChar(char c) {
    return std::isalnum(static_cast<unsigned char>(c)) || c == '_';
}

size_t skipSpaces(const std::string& s, size_t i) {
    while (i < s.size() && std::isspace(static_cast<unsigned char>(s[i]))) ++i;
    return i;
}

// Parses one key argument at `i`: vk_name, ord("X") / ord('X') or a number.
// Returns -1 when it is anything else (a variable, an expression).
int parseKeyArgument(const std::string& s, size_t i) {
    i = skipSpaces(s, i);
    if (s.compare(i, 3, "vk_") == 0) {
        size_t end = i;
        while (end < s.size() && isIdentifierChar(s[end])) ++end;
        auto found = keyConstants().find(s.substr(i, end - i));
        return found == keyConstants().end() ? -1 : found->second;
    }
    if (s.compare(i, 3, "ord") == 0) {
        size_t j = skipSpaces(s, i + 3);
        if (j >= s.size() || s[j] != '(') return -1;
        j = skipSpaces(s, j + 1);
        if (j + 2 >= s.size() || (s[j] != '"' && s[j] != '\'') || s[j + 2] != s[j]) return -1;
        return std::toupper(static_cast<unsigned char>(s[j + 1]));
    }
    if (i < s.size() && std::isdigit(static_cast<unsigned char>(s[i]))) {
        int value = std::atoi(s.c_str() + i);
        return value >= 2 && value <= 255 ? value : -1;
    }
    return -1;
}

void scanCode(const std::string& code, KeyUsageReport& out) {
    if (code.empty()) return;
    size_t checkedArgumentEnd = 0;
    for (size_t i = 0; i < code.size(); ++i) {
        if (i > 0 && isIdentifierChar(code[i - 1])) continue;
        char c = code[i];
        if ((c == 'v' && code.compare(i, 3, "vk_") == 0) || (c == 'o' && code.compare(i, 4, "ord(") == 0)) {
            if (i < checkedArgumentEnd) continue;  // already counted as a check
            int key = parseKeyArgument(code, i);
            if (key > 1) out.mentions[key] += 1;
        } else if (c == 'k' && code.compare(i, 14, "keyboard_check") == 0) {
            size_t j = i + 14;
            while (j < code.size() && isIdentifierChar(code[j])) ++j;
            j = skipSpaces(code, j);
            if (j < code.size() && code[j] == '(') {
                int key = parseKeyArgument(code, j + 1);
                if (key > 1) {
                    out.checks[key] += 1;
                    checkedArgumentEnd = j + 16;
                }
            }
        } else if (c == 'm' && (code.compare(i, 11, "mouse_check") == 0 || code.compare(i, 7, "mouse_x") == 0)) {
            out.usesMouse = true;
        }
    }
}

// `key_ex_correr`, `tecla_saltar`: a key prefix followed by the job.
bool namesAKeyJob(const std::string& name) {
    std::string lower;
    for (char c : name) lower += static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
    for (const char* prefix : {"key_", "tecla_"}) {
        size_t length = std::strlen(prefix);
        if (lower.size() > length && lower.compare(0, length, prefix) == 0) return true;
    }
    return false;
}

// `key_ex_correr=ord('X')`: a variable named after a key job set to a key.
void collectNamedKeys(const std::string& code, std::map<std::string, int>& named) {
    for (size_t i = 0; i < code.size(); ++i) {
        char c = code[i];
        if (!(std::isalpha(static_cast<unsigned char>(c)) || c == '_')) continue;
        if (i > 0 && isIdentifierChar(code[i - 1])) continue;
        size_t end = i;
        while (end < code.size() && isIdentifierChar(code[end])) ++end;
        size_t j = skipSpaces(code, end);
        if (j < code.size() && code[j] == '=' && (j + 1 >= code.size() || code[j + 1] != '=')) {
            std::string name = code.substr(i, end - i);
            if (namesAKeyJob(name) && !named.count(name)) {
                int key = parseKeyArgument(code, j + 1);
                if (key > 1) named[name] = key;
            }
        }
        i = end;
    }
}

// References to those variables that are not their assignment.
void countNamedUses(const std::string& code, const std::map<std::string, int>& named,
                    std::map<std::string, int>& uses) {
    for (size_t i = 0; i < code.size(); ++i) {
        char c = code[i];
        if (!(std::isalpha(static_cast<unsigned char>(c)) || c == '_')) continue;
        if (i > 0 && isIdentifierChar(code[i - 1])) continue;
        size_t end = i;
        while (end < code.size() && isIdentifierChar(code[end])) ++end;
        auto found = named.find(code.substr(i, end - i));
        if (found != named.end()) {
            size_t j = skipSpaces(code, end);
            bool assigned = j < code.size() && code[j] == '=' && (j + 1 >= code.size() || code[j + 1] != '=');
            if (!assigned) uses[found->first] += 1;
        }
        i = end;
    }
}

template <typename Visit>
void forEachCode(GameData& data, Visit visit) {
    auto actions = [&](const std::vector<Action>& list) {
        for (const Action& action : list) {
            for (const std::string& param : action.params) visit(param);
        }
    };
    for (const Object& object : data.objects) {
        if (!object.exists) continue;
        for (const EventHandler& handler : object.events) actions(handler.actions);
    }
    for (const Script& script : data.scripts) {
        if (script.exists) visit(script.source);
    }
    for (const Timeline& timeline : data.timelines) {
        if (!timeline.exists) continue;
        for (const auto& moment : timeline.moments) actions(moment.second);
    }
    for (size_t index = 0; index < data.rooms.size(); ++index) {
        if (!data.rooms[index].exists) continue;
        data.ensureRoom(static_cast<int>(index));
        const Room& room = data.rooms[index];
        visit(room.creationCode);
        for (const RoomInstance& instance : room.instances) visit(instance.creationCode);
    }
}

void scanActions(const std::vector<Action>& actions, KeyUsageReport& out) {
    for (const Action& action : actions) {
        // "Execute code" stores its GML in the first argument.
        if (action.libId == 1 && action.actionId == 603) {
            scanCode(action.params[0], out);
            continue;
        }
        // Drag-and-drop "check key" style actions name the key code.
        if (action.fnName.find("key") != std::string::npos && !action.params[0].empty()
            && std::isdigit(static_cast<unsigned char>(action.params[0][0]))) {
            int key = std::atoi(action.params[0].c_str());
            if (key > 1 && key <= 255) out.checks[key] += 1;
        }
        for (const std::string& param : action.params) scanCode(param, out);
    }
}

}  // namespace

bool analyzeKeyUsage(const std::string& exePath, KeyUsageReport& out, std::string& error) {
    auto data = GameData::load(exePath, error);
    if (!data) return false;
    out.escapeClosesGame = data->settings.escCloseGame;
    out.f4TogglesFullscreen = data->settings.f4Fullscreen;
    for (const Object& object : data->objects) {
        if (!object.exists) continue;
        for (const EventHandler& handler : object.events) {
            // 5 keyboard (held), 9 key press, 10 key release: `sub` is the key.
            if ((handler.type == 5 || handler.type == 9 || handler.type == 10) && handler.sub > 1) {
                out.checks[handler.sub] += 1;
            }
            if (handler.type == 6) out.usesMouse = true;
            scanActions(handler.actions, out);
        }
    }
    for (const Script& script : data->scripts) {
        if (script.exists) scanCode(script.source, out);
    }
    for (const Timeline& timeline : data->timelines) {
        if (!timeline.exists) continue;
        for (const auto& moment : timeline.moments) scanActions(moment.second, out);
    }
    for (size_t index = 0; index < data->rooms.size(); ++index) {
        if (!data->rooms[index].exists) continue;
        data->ensureRoom(static_cast<int>(index));
        const Room& room = data->rooms[index];
        scanCode(room.creationCode, out);
        for (const RoomInstance& instance : room.instances) scanCode(instance.creationCode, out);
    }
    for (const Constant& constant : data->constants) scanCode(constant.expression, out);
    // The game's own key table, kept when its keys are read somewhere.
    std::map<std::string, int> named;
    forEachCode(*data, [&](const std::string& code) { if (!code.empty()) collectNamedKeys(code, named); });
    if (!named.empty()) {
        std::map<std::string, int> uses;
        forEachCode(*data, [&](const std::string& code) { if (!code.empty()) countNamedUses(code, named, uses); });
        for (const auto& entry : named) {
            if (uses[entry.first] > 0) out.namedKeys[entry.first] = entry.second;
        }
    }
    return true;
}

}  // namespace gm8
