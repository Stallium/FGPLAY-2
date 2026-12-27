// FGplay GameMaker 8 runtime — input, sound, files, window and dialogs.
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>

#include <sys/stat.h>
#include <unistd.h>

#include "GMFunctionsCommon.h"
#include "GMRuntime.h"

namespace gm8 {

namespace {

// ---------------------------------------------------------------- timing & input
FN(sleep) {
    g.sleepMs(R(0));
    g.pumpInputFromLoop(false);
    return Value(0.0);
}
bool keyState(Game& g, int k, const bool* table) {
    if (k == 0) {
        for (int i = 1; i < 256; ++i) if (table[i]) return false;
        return true;
    }
    if (k == 1) {
        for (int i = 1; i < 256; ++i) if (table[i]) return true;
        return false;
    }
    (void)g;
    return k > 0 && k < 256 && table[k];
}
FN(keyboard_check) { return Value(keyState(g, I(0), g.input().down)); }
FN(keyboard_check_pressed) { return Value(keyState(g, I(0), g.input().pressed)); }
FN(keyboard_check_released) { return Value(keyState(g, I(0), g.input().released)); }
FN(keyboard_check_direct) {
    int k = I(0);
    if (k == 1) {
        for (int i = 2; i < 256; ++i) if (g.directKeys_[i].load()) return Value(true);
        return Value(false);
    }
    if (k == 0) {
        for (int i = 2; i < 256; ++i) if (g.directKeys_[i].load()) return Value(false);
        return Value(true);
    }
    return Value(k > 1 && k < 256 && g.directKeys_[k].load());
}
FN(keyboard_key_press) {
    int k = I(0);
    if (k > 0 && k < 256) {
        if (!g.input().down[k]) g.input().pressed[k] = true;
        g.input().down[k] = true;
        g.input().lastKey = k;
    }
    return Value(0.0);
}
FN(keyboard_key_release) {
    int k = I(0);
    if (k > 0 && k < 256) {
        if (g.input().down[k]) g.input().released[k] = true;
        g.input().down[k] = false;
    }
    return Value(0.0);
}
FN(keyboard_clear) {
    int k = I(0);
    if (k > 0 && k < 256) g.input().down[k] = g.input().pressed[k] = g.input().released[k] = false;
    return Value(0.0);
}
FN(io_clear) {
    InputState& in = g.input();
    for (int k = 0; k < 256; ++k) in.down[k] = in.pressed[k] = in.released[k] = false;
    for (int k = 0; k < 4; ++k) in.mouseDown[k] = in.mousePressed[k] = in.mouseReleased[k] = false;
    return Value(0.0);
}
FN(io_handle) { g.ioHandle(); return Value(0.0); }
FN(keyboard_wait) { g.waitForKey(); return Value(0.0); }
FN(mouse_wait) { g.waitForKey(true); return Value(0.0); }
bool mouseState(const bool* table, int b) {
    if (b == -1) return table[1] || table[2] || table[3];
    if (b == 0) return !(table[1] || table[2] || table[3]);
    return b >= 1 && b <= 3 && table[b];
}
FN(mouse_check_button) { return Value(mouseState(g.input().mouseDown, I(0))); }
FN(mouse_check_button_pressed) { return Value(mouseState(g.input().mousePressed, I(0))); }
FN(mouse_check_button_released) { return Value(mouseState(g.input().mouseReleased, I(0))); }
FN(mouse_clear) {
    int b = I(0);
    for (int k = 1; k <= 3; ++k)
        if (b == -1 || b == k) g.input().mouseDown[k] = g.input().mousePressed[k] = g.input().mouseReleased[k] = false;
    return Value(0.0);
}
FN(window_mouse_get_x) { return Value(std::floor(g.input().mouseX)); }
FN(window_mouse_get_y) { return Value(std::floor(g.input().mouseY)); }
FN(window_mouse_set) { g.input().mouseX = R(0); g.input().mouseY = R(1); return Value(0.0); }
FN(display_mouse_get_x) { return Value(std::floor(g.input().mouseX)); }
FN(display_mouse_get_y) { return Value(std::floor(g.input().mouseY)); }
FN(display_mouse_set) { g.input().mouseX = R(0); g.input().mouseY = R(1); return Value(0.0); }

// ---------------------------------------------------------------- window & display (a phone has one fixed window)
FN(window_set_fullscreen) { g.windowFullscreen = a[0].truthy(); return Value(0.0); }
FN(window_get_fullscreen) { return Value(g.windowFullscreen); }
FN(window_set_cursor) { return Value(0.0); }
FN(window_get_cursor) { return Value(0.0); }
FN(window_set_region_scale) { g.regionScale = R(0); return Value(0.0); }
FN(window_get_region_scale) { return Value(g.regionScale); }
FN(window_get_width) { return Value(g.renderer().fb().width); }
FN(window_get_height) { return Value(g.renderer().fb().height); }
FN(window_get_x) { return Value(0.0); }
FN(window_get_y) { return Value(0.0); }
FN(window_set_rectangle) { return Value(0.0); }
FN(window_set_position) { return Value(0.0); }
FN(window_set_size) { return Value(0.0); }
FN(window_center) { return Value(0.0); }
FN(window_default) { return Value(0.0); }
FN(window_set_caption) { g.room().caption = S(0); return Value(0.0); }
FN(window_get_caption) { return Value(g.room().caption); }
FN(window_set_visible) { return Value(0.0); }
FN(window_get_visible) { return Value(1.0); }
FN(window_set_showborder) { return Value(0.0); }
FN(window_set_stayontop) { return Value(0.0); }
FN(window_set_color) { return Value(0.0); }
FN(display_get_width) { return Value(g.renderer().fb().width); }
FN(display_get_height) { return Value(g.renderer().fb().height); }
FN(display_get_colordepth) { return Value(32.0); }
FN(display_get_frequency) { return Value(60.0); }
FN(display_set_size) { return Value(0.0); }
FN(set_synchronization) { return Value(0.0); }
FN(set_automatic_draw) { return Value(0.0); }

// ---------------------------------------------------------------- dialogs (show_message & co. are in GMDialogs.cpp)
FN(get_open_filename) { return Value(""); }
FN(get_save_filename) { return Value(""); }
FN(show_image) { return Value(0.0); }
FN(show_info) { return Value(0.0); }
FN(load_info) { return Value(0.0); }
FN(message_background) { return Value(0.0); }
FN(message_alpha) { return Value(0.0); }
FN(message_button) { return Value(0.0); }
FN(message_text_font) { return Value(0.0); }
FN(message_button_font) { return Value(0.0); }
FN(message_input_font) { return Value(0.0); }
FN(message_mouse_color) { return Value(0.0); }
FN(message_input_color) { return Value(0.0); }
FN(message_caption) { return Value(0.0); }
FN(message_position) { return Value(0.0); }
FN(message_size) { return Value(0.0); }
FN(clipboard_set_text) { g.clipboard = S(0); return Value(0.0); }
FN(clipboard_get_text) { return Value(g.clipboard); }
FN(clipboard_has_text) { return Value(!g.clipboard.empty()); }
FN(parameter_count) { return Value(0.0); }
FN(parameter_string) { return Value(""); }
FN(environment_get_variable) { return Value(""); }
FN(splash_show_image) { return Value(0.0); }
FN(splash_show_video) { return Value(0.0); }
FN(splash_show_text) { return Value(0.0); }
FN(execute_program) { g.warnOnce("exec", "execute_program no está disponible"); return Value(0.0); }
FN(execute_shell) { g.warnOnce("exec", "execute_shell no está disponible"); return Value(0.0); }

// ---------------------------------------------------------------- sound
FN(sound_play) { g.soundPlay(I(0), false); return Value(0.0); }
FN(sound_loop) { g.soundPlay(I(0), true); return Value(0.0); }
FN(sound_stop) { g.platform().soundStop(I(0)); return Value(0.0); }
FN(sound_stop_all) { g.platform().soundStopAll(); return Value(0.0); }
FN(sound_isplaying) { return Value(g.platform().soundIsPlaying(I(0))); }
FN(sound_volume) {
    int i = I(0);
    if (i >= 0 && i < static_cast<int>(g.data().sounds.size())) g.data().sounds[i].volume = R(1);
    g.platform().soundSetVolume(i, R(1));
    return Value(0.0);
}
FN(sound_global_volume) { g.platform().soundGlobalVolume(R(0)); return Value(0.0); }
FN(sound_fade) {
    int i = I(0);
    if (i >= 0 && i < static_cast<int>(g.data().sounds.size())) g.data().sounds[i].volume = R(1);
    g.platform().soundFade(i, R(1), I(2));
    return Value(0.0);
}
FN(sound_pan) { return Value(0.0); }
FN(sound_exists) { int i = I(0); return Value(i >= 0 && i < static_cast<int>(g.data().sounds.size()) && g.data().sounds[i].exists); }
FN(sound_get_name) { int i = I(0); return Value(i >= 0 && i < static_cast<int>(g.data().sounds.size()) ? g.data().sounds[i].name : std::string()); }
FN(sound_get_kind) { int i = I(0); if (i < 0 || i >= static_cast<int>(g.data().sounds.size())) return Value(-1); g.data().ensureSound(i); return Value(g.data().sounds[i].kind); }
FN(sound_replace) { return Value(g.soundReplace(I(0), S(1), I(2))); }
FN(sound_add) {
    Sound s;
    s.name = "__newsound";
    s.exists = true;
    s.loaded = true;
    g.data().sounds.push_back(std::move(s));
    int index = static_cast<int>(g.data().sounds.size() - 1);
    g.soundReplace(index, S(0), I(1));
    return Value(index);
}
FN(sound_delete) {
    int i = I(0);
    if (i >= 0 && i < static_cast<int>(g.data().sounds.size())) {
        g.platform().soundStop(i);
        g.data().sounds[i].exists = false;
    }
    return Value(0.0);
}
FN(sound_effect_set) { return Value(0.0); }
FN(sound_background_tempo) { return Value(0.0); }
FN(sound_set_search_directory) { return Value(0.0); }

// ---------------------------------------------------------------- files
int allocFile(Game& g) {
    auto& files = g.files();
    for (size_t k = 1; k < files.size(); ++k)
        if (!files[k].open) return static_cast<int>(k);
    return -1;
}
FileHandle* fileAt(Game& g, int index) {
    auto& files = g.files();
    if (index < 1 || index >= static_cast<int>(files.size()) || !files[index].open) {
        g.warnOnce("file:" + std::to_string(index), "archivo no abierto: " + std::to_string(index));
        return nullptr;
    }
    return &files[index];
}
int openText(Game& g, const std::string& gmPath, int mode) {
    int index = allocFile(g);
    if (index < 0) throw GMLError("demasiados archivos abiertos");
    FileHandle& f = g.files()[index];
    f = FileHandle();
    f.path = gmPath;
    f.mode = mode;
    if (mode == 0) {
        std::string data;
        if (!g.gameFiles().read(gmPath, data)) {
            g.warnOnce("nofile:" + gmPath, "archivo no encontrado: " + gmPath);
            return -1;
        }
        f.bin.assign(data.begin(), data.end());
    } else if (mode == 1 && !g.gameFiles().isFile(gmPath)) {
        // It exists from now on. A file that was there keeps its content until this one
        // is complete, at file_text_close.
        g.writeFile(gmPath, "");
    }
    f.binPos = 0;
    f.open = true;
    return index;
}
FN(file_text_open_read) { return Value(openText(g, S(0), 0)); }
FN(file_text_open_write) { return Value(openText(g, S(0), 1)); }
FN(file_text_open_append) { return Value(openText(g, S(0), 2)); }
FN(file_text_close) {
    if (FileHandle* f = fileAt(g, I(0))) {
        if (f->mode == 1) g.writeFile(f->path, f->writeBuffer);
        if (f->mode == 2 && !g.gameFiles().append(f->path, f->writeBuffer)) g.reportWriteFailure(f->path);
        *f = FileHandle();
    }
    return Value(0.0);
}
FN(file_text_read_string) {
    FileHandle* f = fileAt(g, I(0));
    if (!f || f->mode != 0) return Value("");
    size_t start = f->binPos, end = start;
    while (end < f->bin.size() && f->bin[end] != '\n') ++end;
    size_t stop = end;
    if (stop > start && f->bin[stop - 1] == '\r') --stop;
    f->binPos = stop;
    return Value(std::string(f->bin.begin() + static_cast<long>(start), f->bin.begin() + static_cast<long>(stop)));
}
FN(file_text_read_real) {
    FileHandle* f = fileAt(g, I(0));
    if (!f || f->mode != 0) return Value(0.0);
    std::string text;
    bool period = false, nonspace = false;
    while (f->binPos < f->bin.size()) {
        uint8_t b = f->bin[f->binPos];
        if ((b == ' ' || b == '-') && !nonspace) {
            text.push_back(static_cast<char>(b));
            ++f->binPos;
            continue;
        }
        nonspace = true;
        if (b == '.' || b == ',') {
            if (period) break;
            period = true;
            text.push_back('.');
            ++f->binPos;
            continue;
        }
        if (b < '0' || b > '9') {
            if (b != '\r') ++f->binPos;  // the terminating character is consumed, CR is kept for readln
            break;
        }
        text.push_back(static_cast<char>(b));
        ++f->binPos;
    }
    std::string clean;
    bool minus = false;
    for (char ch : text) {
        if (ch == ' ') continue;
        if (ch == '-') {
            if (minus) continue;
            minus = true;
        }
        clean.push_back(ch);
    }
    if (!clean.empty() && clean.back() == '.') clean.pop_back();
    return Value(clean.empty() ? 0.0 : std::strtod(clean.c_str(), nullptr));
}
FN(file_text_readln) {
    FileHandle* f = fileAt(g, I(0));
    if (!f || f->mode != 0) return Value(0.0);
    while (f->binPos < f->bin.size() && f->bin[f->binPos] != '\n') ++f->binPos;
    if (f->binPos < f->bin.size()) ++f->binPos;
    return Value(0.0);
}
FN(file_text_eof) { FileHandle* f = fileAt(g, I(0)); return Value(!f || f->binPos >= f->bin.size()); }
FN(file_text_eoln) {
    FileHandle* f = fileAt(g, I(0));
    if (!f || f->binPos >= f->bin.size()) return Value(true);
    return Value(f->bin[f->binPos] == '\r' || f->bin[f->binPos] == '\n');
}
FN(file_text_write_string) { if (FileHandle* f = fileAt(g, I(0))) f->writeBuffer += a[1].isString() ? a[1].str() : realToString(a[1].real()); return Value(0.0); }
FN(file_text_write_real) {
    if (FileHandle* f = fileAt(g, I(0))) {
        double v = R(1);
        char buf[64];
        if (v == std::floor(v)) std::snprintf(buf, sizeof buf, " %.0f", v);
        else std::snprintf(buf, sizeof buf, " %.6f", v);
        f->writeBuffer += buf;
    }
    return Value(0.0);
}
FN(file_text_writeln) { if (FileHandle* f = fileAt(g, I(0))) f->writeBuffer += "\r\n"; return Value(0.0); }

FN(file_bin_open) {
    int index = allocFile(g);
    if (index < 0) throw GMLError("demasiados archivos abiertos");
    FileHandle& f = g.files()[index];
    f = FileHandle();
    f.path = S(0);
    f.mode = 3;
    std::string data;
    if (g.gameFiles().read(f.path, data)) f.bin.assign(data.begin(), data.end());
    else if (I(1) == 0) {
        g.warnOnce("nofile:" + S(0), "archivo no encontrado: " + S(0));
        return Value(-1);
    } else {
        f.binDirty = true;
    }
    f.open = true;
    return Value(index);
}
FN(file_bin_close) {
    if (FileHandle* f = fileAt(g, I(0))) {
        if (f->binDirty) g.writeFile(f->path, std::string(f->bin.begin(), f->bin.end()));
        *f = FileHandle();
    }
    return Value(0.0);
}
FN(file_bin_read_byte) {
    FileHandle* f = fileAt(g, I(0));
    if (!f || f->binPos >= f->bin.size()) return Value(0.0);
    return Value(static_cast<double>(f->bin[f->binPos++]));
}
FN(file_bin_write_byte) {
    if (FileHandle* f = fileAt(g, I(0))) {
        if (f->binPos >= f->bin.size()) f->bin.resize(f->binPos + 1);
        f->bin[f->binPos++] = static_cast<uint8_t>(I(1) & 0xFF);
        f->binDirty = true;
    }
    return Value(0.0);
}
FN(file_bin_seek) { if (FileHandle* f = fileAt(g, I(0))) f->binPos = static_cast<size_t>(std::max(0, I(1))); return Value(0.0); }
FN(file_bin_size) { FileHandle* f = fileAt(g, I(0)); return Value(f ? static_cast<double>(f->bin.size()) : 0.0); }
FN(file_bin_position) { FileHandle* f = fileAt(g, I(0)); return Value(f ? static_cast<double>(f->binPos) : 0.0); }
FN(file_bin_rewrite) { if (FileHandle* f = fileAt(g, I(0))) { f->bin.clear(); f->binPos = 0; f->binDirty = true; } return Value(0.0); }

FN(file_exists) { return Value(g.gameFiles().isFile(S(0))); }
FN(directory_exists) { return Value(g.gameFiles().isDirectory(S(0))); }
FN(directory_create) { g.gameFiles().makeDirectory(S(0)); return Value(0.0); }
FN(file_delete) { g.gameFiles().remove(S(0)); return Value(0.0); }
FN(file_rename) {
    std::string from = S(0), to = S(1);
    if (!g.gameFiles().isFile(from) || g.gameFiles().isFile(to) || g.gameFiles().isDirectory(to)) return Value(0.0);
    if (!g.gameFiles().rename(from, to)) g.reportWriteFailure(to);
    return Value(0.0);
}
FN(file_copy) {
    std::string data, to = S(1);
    if (g.gameFiles().read(S(0), data)) g.writeFile(to, data);
    return Value(0.0);
}
FN(filename_name) { std::string s = S(0); size_t p = s.find_last_of("\\/"); return Value(p == std::string::npos ? s : s.substr(p + 1)); }
FN(filename_path) { std::string s = S(0); size_t p = s.find_last_of("\\/"); return Value(p == std::string::npos ? std::string() : s.substr(0, p + 1)); }
FN(filename_dir) { std::string s = S(0); size_t p = s.find_last_of("\\/"); return Value(p == std::string::npos ? std::string() : s.substr(0, p)); }
FN(filename_ext) {
    std::string s = S(0);
    size_t p = s.find_last_of('.'), q = s.find_last_of("\\/");
    if (p == std::string::npos || (q != std::string::npos && p < q)) return Value("");
    return Value(s.substr(p));
}
FN(filename_change_ext) {
    std::string s = S(0);
    size_t p = s.find_last_of('.'), q = s.find_last_of("\\/");
    if (p != std::string::npos && (q == std::string::npos || p > q)) s = s.substr(0, p);
    return Value(s + S(1));
}

} // namespace

void addIOFunctions(std::vector<BuiltinFunction>& out) {
    const BuiltinFunction table[] = {
        REG(sleep, 1, 1), REG(keyboard_check, 1, 1), REG(keyboard_check_pressed, 1, 1),
        REG(keyboard_check_released, 1, 1), REG(keyboard_check_direct, 1, 1), REG(keyboard_key_press, 1, 1),
        REG(keyboard_key_release, 1, 1), REG(keyboard_clear, 1, 1), REG(io_clear, 0, 0), REG(io_handle, 0, 0),
        REG(keyboard_wait, 0, 0), REG(mouse_wait, 0, 0), REG(mouse_check_button, 1, 1),
        REG(mouse_check_button_pressed, 1, 1), REG(mouse_check_button_released, 1, 1), REG(mouse_clear, 1, 1),
        REG(window_mouse_get_x, 0, 0), REG(window_mouse_get_y, 0, 0), REG(window_mouse_set, 2, 2),
        REG(display_mouse_get_x, 0, 0), REG(display_mouse_get_y, 0, 0), REG(display_mouse_set, 2, 2),
        REG(window_set_fullscreen, 1, 1), REG(window_get_fullscreen, 0, 0), REG(window_set_cursor, 1, 1),
        REG(window_get_cursor, 0, 0), REG(window_set_region_scale, 2, 2), REG(window_get_region_scale, 0, 0),
        REG(window_get_width, 0, 0), REG(window_get_height, 0, 0), REG(window_get_x, 0, 0), REG(window_get_y, 0, 0),
        REG(window_set_rectangle, 4, 4), REG(window_set_position, 2, 2), REG(window_set_size, 2, 2),
        REG(window_center, 0, 0), REG(window_default, 0, 0), REG(window_set_caption, 1, 1),
        REG(window_get_caption, 0, 0), REG(window_set_visible, 1, 1), REG(window_get_visible, 0, 0),
        REG(window_set_showborder, 1, 1), REG(window_set_stayontop, 1, 1), REG(window_set_color, 1, 1),
        REG(display_get_width, 0, 0), REG(display_get_height, 0, 0), REG(display_get_colordepth, 0, 0),
        REG(display_get_frequency, 0, 0), REG(display_set_size, 2, 2), REG(set_synchronization, 1, 1),
        REG(set_automatic_draw, 1, 1), REG(get_open_filename, 2, 2), REG(get_save_filename, 2, 2), REG(show_image, 3, 3),
        REG(show_info, 0, 0), REG(load_info, 1, 1), REG(message_background, 1, 1), REG(message_alpha, 1, 1),
        REG(message_button, 1, 1), REG(message_text_font, 4, 4), REG(message_button_font, 4, 4),
        REG(message_input_font, 4, 4), REG(message_mouse_color, 1, 1), REG(message_input_color, 1, 1),
        REG(message_caption, 2, 2), REG(message_position, 2, 2), REG(message_size, 2, 2),
        REG(clipboard_set_text, 1, 1), REG(clipboard_get_text, 0, 0), REG(clipboard_has_text, 0, 0),
        REG(parameter_count, 0, 0), REG(parameter_string, 1, 1), REG(environment_get_variable, 1, 1),
        REG(splash_show_image, 2, 2), REG(splash_show_video, 2, 2), REG(splash_show_text, 2, 2),
        REG(execute_program, 3, 3), REG(execute_shell, 2, 2), REG(sound_play, 1, 1), REG(sound_loop, 1, 1),
        REG(sound_stop, 1, 1), REG(sound_stop_all, 0, 0), REG(sound_isplaying, 1, 1), REG(sound_volume, 2, 2),
        REG(sound_global_volume, 1, 1), REG(sound_fade, 3, 3), REG(sound_pan, 2, 2), REG(sound_exists, 1, 1),
        REG(sound_get_name, 1, 1), REG(sound_get_kind, 1, 1), REG(sound_replace, 4, 4), REG(sound_add, 3, 3),
        REG(sound_delete, 1, 1), REG(sound_effect_set, 2, 2), REG(sound_background_tempo, 1, 1),
        REG(sound_set_search_directory, 1, 1), REG(file_text_open_read, 1, 1), REG(file_text_open_write, 1, 1),
        REG(file_text_open_append, 1, 1), REG(file_text_close, 1, 1), REG(file_text_read_string, 1, 1),
        REG(file_text_read_real, 1, 1), REG(file_text_readln, 1, 1), REG(file_text_eof, 1, 1),
        REG(file_text_eoln, 1, 1), REG(file_text_write_string, 2, 2), REG(file_text_write_real, 2, 2),
        REG(file_text_writeln, 1, 1), REG(file_bin_open, 2, 2), REG(file_bin_close, 1, 1),
        REG(file_bin_read_byte, 1, 1), REG(file_bin_write_byte, 2, 2), REG(file_bin_seek, 2, 2),
        REG(file_bin_size, 1, 1), REG(file_bin_position, 1, 1), REG(file_bin_rewrite, 1, 1), REG(file_exists, 1, 1),
        REG(directory_exists, 1, 1), REG(directory_create, 1, 1), REG(file_delete, 1, 1), REG(file_rename, 2, 2),
        REG(file_copy, 2, 2), REG(filename_name, 1, 1), REG(filename_path, 1, 1), REG(filename_dir, 1, 1),
        REG(filename_ext, 1, 1), REG(filename_change_ext, 2, 2),
    };
    out.insert(out.end(), std::begin(table), std::end(table));
}

} // namespace gm8
