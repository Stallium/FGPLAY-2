// FGplay GameMaker 8 runtime — headless harness for engine tests (macOS).
//
//   gm8-headless --exe Game.exe [--dir gamedir] [--save-dir dir] [--frames N] [--shot-every K] [--out dir]
//                [--keys "frame:key,frame:key"] [--expect-room NAME] [--realtime] [--seed N]
//                [--script FILE [--follow]]
//   gm8-headless --exe Game.exe --compile-all
//   gm8-headless --selftest
//   gm8-headless --storage-selftest emptydir [--full-disk dir]   (where the game's files go)
//   gm8-headless --midi-selftest SoundFont.sf2 song.mid
//   gm8-headless --particle-shapes sheet.png   (the 14 pt_shape_* images and their radial profiles)
//
// Runs the game without a window, saves PNG captures and prints the rooms it visits.
// --script drives the game with one command per line (see Driver below); --follow keeps
// waiting for lines appended to FILE, which allows interactive sessions.
#import <Foundation/Foundation.h>

#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <functional>
#include <map>
#include <memory>
#include <set>
#include <sstream>
#include <string>
#include <thread>
#include <vector>

#include "../Apple/GM8ApplePlatform.h"
#include "../Core/GMRuntime.h"

// A pause menu is up: what is typed there belongs to the menu, not to the game underneath.
static int pausedKeysTest() {
    gm8::ApplePlatform platform("", false);
    gm8::Game game(std::unique_ptr<gm8::GameData>(new gm8::GameData()), platform, ".");
    auto key = [&](int code, bool down) {
        gm8::HostInputEvent e;
        e.kind = down ? gm8::HostInputEvent::KeyDown : gm8::HostInputEvent::KeyUp;
        e.code = code;
        game.pushInput(e);
    };
    auto eval = [&](const char* gml) {
        return game.runCode(game.compileCached(gml, gml), game.dummy(), game.dummy(), -1, 0, -1).truthy();
    };
    int failures = 0;
    auto expect = [&](bool ok, const char* what) {
        if (ok) return;
        ++failures;
        std::printf("SELFTEST FAIL paused keys: %s\n", what);
    };
    key(39, true);
    game.processHostInput();
    expect(game.input().down[39], "a held key reaches the game while it plays");
    game.setPaused(true);
    gm8::HostInputEvent typed;
    typed.kind = gm8::HostInputEvent::Char;
    typed.code = 'a';
    game.pushInput(typed);
    key(27, true);
    key(27, false);
    game.setPaused(false);
    game.processHostInput();
    expect(!game.input().pressed[27] && !game.input().down[27], "Esc pressed in the menu stays there");
    expect(game.input().keyboardString.empty(), "text typed in the menu stays there");
    expect(!game.input().down[39] && !eval("return keyboard_check_direct(39);"), "a held key is let go when the menu opens");
    key(39, true);
    game.processHostInput();
    expect(game.input().down[39] && eval("return keyboard_check_direct(39);"), "keys work again after the menu");
    return failures;
}

// A finger can touch and leave the D-pad between two steps: the game must still see the key.
static int shortTapTest() {
    gm8::ApplePlatform platform("", false);
    gm8::Game game(std::unique_ptr<gm8::GameData>(new gm8::GameData()), platform, ".");
    auto tap = [&](int code) {
        for (auto kind : {gm8::HostInputEvent::KeyDown, gm8::HostInputEvent::KeyUp}) {
            gm8::HostInputEvent e;
            e.kind = kind;
            e.code = code;
            game.pushInput(e);
        }
    };
    auto check = [&](int code) {
        std::string gml = "return keyboard_check(" + std::to_string(code) + ");";
        return game.runCode(game.compileCached(gml, gml), game.dummy(), game.dummy(), -1, 0, -1).truthy();
    };
    int failures = 0;
    auto expect = [&](bool ok, const char* what) {
        if (ok) return;
        ++failures;
        std::printf("SELFTEST FAIL short taps: %s\n", what);
    };
    tap(39);
    tap(37);
    game.processHostInput();
    expect(check(39) && !check(37), "a tap shorter than a step is seen for one step");
    game.processHostInput();
    expect(!check(39) && check(37), "the next tap is seen in its turn");
    game.processHostInput();
    expect(!check(39) && !check(37), "and then let go");
    return failures;
}

// A game may ask for a key before it draws anything. The app switches its loading screen for the
// touch controls at the first picture, so the wait itself has to show one.
static int firstWaitTest() {
    struct Case { const char* code; bool mouse; };
    static const Case cases[] = {
        {"keyboard_wait();", false},
        {"mouse_wait();", true},
        {"while (!keyboard_check(32)) io_handle();", false},
        {"while (!keyboard_check_direct(32)) sleep(5);", false},
    };
    int failures = 0;
    for (const Case& c : cases) {
        std::unique_ptr<gm8::GameData> data(new gm8::GameData());
        gm8::Room room;
        room.name = "first";
        room.exists = room.loaded = true;
        room.width = 320;
        room.height = 240;
        room.creationCode = std::string(c.code) + " global.answered = 1; game_end();";
        data->rooms.push_back(room);
        data->roomOrder.push_back(0);
        gm8::ApplePlatform platform("", false);
        gm8::Game game(std::move(data), platform, ".");
        std::atomic<bool> finished{false};
        std::thread thread([&] {
            game.run();
            finished.store(true);
        });
        auto waitFor = [](const std::function<bool()>& done) {
            for (int i = 0; i < 400 && !done(); ++i) std::this_thread::sleep_for(std::chrono::milliseconds(5));
            return done();
        };
        int width = 0, height = 0;
        bool shown = waitFor([&] {
            return platform.readFrame([&](const uint32_t*, int w, int h, uint64_t) { width = w; height = h; });
        });
        gm8::HostInputEvent e;
        e.kind = c.mouse ? gm8::HostInputEvent::MouseDown : gm8::HostInputEvent::KeyDown;
        e.code = c.mouse ? 1 : 32;
        game.pushInput(e);
        bool answered = waitFor([&] { return finished.load(); });
        if (!answered) game.requestStop();
        thread.join();
        if (!shown || width != 320 || height != 240 || !answered) {
            ++failures;
            std::printf("SELFTEST FAIL first wait: %s picture=%dx%d answered=%d\n", c.code, width, height, answered);
        }
    }
    return failures;
}

// Interpreter self-test on an empty game: GML snippets and the string they must return.
static int runSelfTest() {
    struct Case { const char* code; const char* expected; };
    static const Case cases[] = {
        {"return 1+2*3;", "7"},
        {"return string(1/3);", "0.33"},
        {"return string(2.5) + string(4);", "2.504"},
        {"return 5 mod 3;", "2"},
        {"return -5 mod 3;", "-2"},
        {"return 7 div 2;", "3"},
        {"return round(2.5) + round(3.5);", "6"},
        {"return 2 + 3 = 5;", "1"},
        {"return 1 | 2 & 3;", "3"},
        {"return 0.1 + 0.2 == 0.3;", "1"},
        {"return 0.5 && 1;", "1"},
        {"return 0.4 || 0;", "0"},
        {"a=0; for(i=0;i<10;i+=1) a+=i; return a;", "45"},
        {"var s; s='ab'; s+=\"cd\"; return s;", "abcd"},
        {"n=0; repeat(4) n+=2; return n;", "8"},
        {"i=0; do { i+=1 } until (i>=3) return i;", "3"},
        {"k=0; while (k < 5) { k += 1; if (k == 3) break; } return k;", "3"},
        {"x=2; switch(x){case 1: return 'a'; case 2: return 'b'; default: return 'c'}", "b"},
        {"x=9; switch(x){case 1: return 'a'; default: return 'c'}", "c"},
        {"a[3]=5; a[1,2]=7; return a[3]+a[1,2];", "12"},
        {"b=4; b[0]=6; return b;", "6"},
        {"globalvar gv; gv=3; return global.gv;", "3"},
        {"global.q = 'z'; return global.q;", "z"},
        {"return chr(65)+string(ord('B'));", "A66"},
        {"return string_copy('hola mundo',6,5);", "mundo"},
        {"return string_pos('mu','hola mundo');", "6"},
        {"return string_replace_all('a-b-c','-','+');", "a+b+c"},
        {"return string_length(string_repeat('ab',3));", "6"},
        {"return string_upper('\xF1" "and\xFA');", "\xD1" "AND\xDA"},  // cp1252 ñandú → ÑANDÚ
        {"return is_string(\"x\") + is_real(1);", "2"},
        {"return max(3, 9, 4) - min(3, 9, 4);", "6"},
        {"return point_direction(0,0,0,-10);", "90"},
        {"return lengthdir_x(10, 180);", "-10"},
        {"return real('  12.5');", "12.50"},
        {"return $FF;", "255"},
        {"if 3 > 2 then return 'yes' else return 'no'", "yes"},
        {"begin v = 1; v *= 5; end; return v;", "5"},
        {"return make_color_rgb(255,0,0) == c_red;", "1"},
        {"return argument_count_missing = 0", "1"},
        // Comparing a real with a string is never an error in GM8: only != is true.
        {"return (1 = '1') + (1 != 'a') * 10 + ('b' > 1) * 100 + (2 <= 'x') * 1000;", "10"},
        {"return max(1, 2,);", "2"},  // trailing comma in a call
        {"argument = 7; return string(argument0 + argument) + string(argument <= 0);", "140"},  // bare argument = argument[0]
        // Without `return`, code yields its last assignment or call statement (GM8 behaviour).
        {"x = 3; x += 4;", "7"},
        {"y = 2; if (y > 1) exit; y = 9;", "2"},
        {"z = 1; repeat (3) z *= 2;", "8"},
        {"q = 5; max(1, 7);", "7"},
        {"w = 'a'; if (w == 'b') w = 'c';", "a"},
        {"random_set_seed(42); a = random(100); random_set_seed(42); return a == random(100);", "1"},
        {"random_set_seed(7); return random_get_seed();", "7"},
        {"random_set_seed(1); ok = 1; repeat (2000) { v = irandom(3); if (v < 0 || v > 3 || v != floor(v)) ok = 0; } return ok;", "1"},
        {"random_set_seed(3); s = 0; repeat (400) s += choose(1, 2); return s > 500 && s < 700;", "1"},
        {"random_set_seed(9); lo = 10; hi = 0; repeat (500) { v = irandom_range(2, 4); lo = min(lo, v); hi = max(hi, v); } return string(lo) + string(hi);", "24"},
        {"f = font_add('Arial', 12, false, false, 32, 255); draw_set_font(f); return (f >= 0) + (string_width('Hola') > 10) * 10;", "11"},
        {"draw_set_font(-1); return string_height('A#B') > string_height('A');", "1"},
    };
    std::unique_ptr<gm8::GameData> data(new gm8::GameData());
    gm8::ApplePlatform platform("", false);
    gm8::Game game(std::move(data), platform, ".");
    game.setHeadless(true);
    int failures = 0, index = 0;
    for (const Case& c : cases) {
        ++index;
        gm8::Code* code = game.compileCached(c.code, "selftest " + std::to_string(index));
        gm8::Value v;
        try {
            v = game.runCode(code, game.dummy(), game.dummy(), -1, 0, -1);
        } catch (...) {
            v = gm8::Value("<exception>");
        }
        std::string got = v.isString() ? v.str() : gm8::realToString(v.real());
        bool ok = code && code->ok && got == c.expected;
        if (!ok) {
            ++failures;
            std::printf("SELFTEST FAIL #%d %s => %s (expected %s)%s%s\n", index, c.code, got.c_str(), c.expected,
                        code && !code->ok ? " compile: " : "", code && !code->ok ? code->error.c_str() : "");
        }
    }
    // Executable detection on a synthetic header (no game data needed).
    std::string path = std::string(std::getenv("TMPDIR") ? std::getenv("TMPDIR") : "/tmp") + "/fgplay-gm8-header.bin";
    if (FILE* f = std::fopen(path.c_str(), "wb")) {
        std::vector<uint8_t> bytes(2000016, 0);
        bytes[0] = 'M';
        bytes[1] = 'Z';
        uint32_t magic = 1234321, version = 800;
        std::memcpy(&bytes[2000000], &magic, 4);
        std::memcpy(&bytes[2000004], &version, 4);
        std::fwrite(bytes.data(), 1, bytes.size(), f);
        std::fclose(f);
        if (!gm8::GameData::isGM80Executable(path)) {
            ++failures;
            std::printf("SELFTEST FAIL header detection\n");
        }
        version = 810;
        if ((f = std::fopen(path.c_str(), "r+b"))) {
            std::fseek(f, 2000004, SEEK_SET);
            std::fwrite(&version, 4, 1, f);
            std::fclose(f);
            if (gm8::GameData::isGM80Executable(path)) {
                ++failures;
                std::printf("SELFTEST FAIL GM8.1 header accepted\n");
            }
        }
        std::remove(path.c_str());
    }
    failures += pausedKeysTest() + shortTapTest() + firstWaitTest();
    std::printf("SELFTEST %s %d/%d\n", failures ? "FAIL" : "PASS",
                static_cast<int>(sizeof cases / sizeof cases[0]) + 14 - failures,
                static_cast<int>(sizeof cases / sizeof cases[0]) + 14);
    return failures ? 1 : 0;
}

// Writes the built-in particle shapes side by side (white on black) and prints, for each, the
// mean alpha (0-255) in rings 2 px wide from the centre outwards.
static int dumpParticleShapes(const std::string& file) {
    std::unique_ptr<gm8::GameData> data(new gm8::GameData());
    gm8::ApplePlatform platform("", false);
    gm8::Game game(std::move(data), platform, ".");
    const int n = 14, w = 64;
    std::vector<uint32_t> img(static_cast<size_t>(n) * w * w, 0xFF000000u);
    for (int k = 0; k < n; ++k) {
        const gm8::Frame& f = game.particles().shapeImage(k);
        double sum[17] = {}, cnt[17] = {};
        for (int y = 0; y < w; ++y)
            for (int x = 0; x < w; ++x) {
                uint32_t a = f.pixels[static_cast<size_t>(y) * w + x] >> 24;
                img[static_cast<size_t>(y) * n * w + k * w + x] = 0xFF000000u | (a << 16) | (a << 8) | a;
                int ring = std::min(16, static_cast<int>(std::hypot(x + 0.5 - 32, y + 0.5 - 32)) / 2);
                sum[ring] += a;
                cnt[ring] += 1;
            }
        std::printf("SHAPE %2d", k);
        for (int r = 0; r < 17; ++r) std::printf(" %3.0f", cnt[r] ? sum[r] / cnt[r] : 0);
        std::printf("\n");
    }
    gm8::writePNG(file, img.data(), n * w, w);
    return 0;
}

// Compiles every piece of GML in the game and reports what the runtime does not know.
static int runCompileAll(gm8::Game& game) {
    gm8::GameData& data = game.data();
    std::map<std::string, int> unknownFns, badArgc;
    std::map<std::string, std::string> unknownWhere;
    std::set<int> assigned, read;
    int units = 0, errors = 0;
    auto scan = [&](const std::string& source, const std::string& name) {
        if (source.empty()) return;
        ++units;
        auto code = gm8::compileGML(source, name, game);
        if (!code->ok) {
            ++errors;
            std::printf("COMPILE-ERROR %s: %s\n", name.c_str(), code->error.c_str());
            return;
        }
        for (auto& up : code->arena) {
            gm8::Node* n = up.get();
            switch (n->k) {
            case gm8::NK::CallUnknown:
                if (!unknownFns[n->cv.str()]++) unknownWhere[n->cv.str()] = name;
                break;
            case gm8::NK::CallBuiltin: {
                int argc = static_cast<int>(n->list.size());
                if (argc < n->fn->minArgs || (n->fn->maxArgs >= 0 && argc > n->fn->maxArgs))
                    ++badArgc[std::string(n->fn->name) + "/" + std::to_string(argc)];
                break;
            }
            case gm8::NK::Assign:
                if (n->a->k == gm8::NK::Field || n->a->k == gm8::NK::FieldOf || n->a->k == gm8::NK::Global)
                    assigned.insert(n->a->id);
                break;
            case gm8::NK::GlobalvarDecl:
                for (gm8::Node* s : n->list) assigned.insert(s->id);
                break;
            case gm8::NK::Field:
            case gm8::NK::FieldOf:
            case gm8::NK::Global:
                read.insert(n->id);
                break;
            default:
                break;
            }
        }
    };
    for (auto& s : data.scripts)
        if (s.exists) scan(s.source, "script " + s.name);
    for (auto& o : data.objects) {
        if (!o.exists) continue;
        for (auto& ev : o.events)
            for (auto& a : ev.actions) {
                if (a.libId == 1 && a.actionId == 603) scan(a.params[0], o.name + " ev" + std::to_string(ev.type) + ":" + std::to_string(ev.sub));
                else if (!(a.libId == 1 && (a.actionId == 604 || a.actionId == 601)))
                    std::printf("DND %s ev%d:%d lib %d action %d\n", o.name.c_str(), ev.type, ev.sub, a.libId, a.actionId);
            }
    }
    for (size_t r = 0; r < data.rooms.size(); ++r) {
        if (!data.rooms[r].exists) continue;
        data.ensureRoom(static_cast<int>(r));
        auto& room = data.rooms[r];
        scan(room.creationCode, "room " + room.name);
        for (auto& inst : room.instances) scan(inst.creationCode, "room " + room.name + " instance " + std::to_string(inst.id));
    }
    for (auto& kv : unknownFns)
        std::printf("UNKNOWN-FUNCTION %s x%d (first in %s)\n", kv.first.c_str(), kv.second, unknownWhere[kv.first].c_str());
    for (auto& kv : badArgc) std::printf("ARGC %s x%d\n", kv.first.c_str(), kv.second);
    int neverSet = 0;
    for (int sym : read)
        if (!assigned.count(sym)) {
            std::printf("NEVER-ASSIGNED %s\n", game.symbolName(sym).c_str());
            ++neverSet;
        }
    const gm8::Settings& st = data.settings;
    std::printf("SETTINGS escCloseGame=%d f5SaveF6Load=%d f9Screenshot=%d treatCloseAsEsc=%d showErrors=%d zeroUninit=%d "
                "fullscreen=%d scaling=%d interpolate=%d\n",
                st.escCloseGame, st.f5SaveF6Load, st.f9Screenshot, st.treatCloseAsEsc, st.showErrorMessages,
                st.zeroUninitializedVars, st.fullscreen, st.scaling, st.interpolatePixels);
    std::printf("COMPILE-ALL units=%d errors=%d unknown-functions=%zu never-assigned=%d\n", units, errors,
                unknownFns.size(), neverSet);
    return errors ? 1 : 0;
}

// Writes every script, object event and room code as text files (for reading the game's logic).
static int dumpGML(gm8::GameData& data, const std::string& dir) {
    auto clean = [](std::string s) {
        for (char& ch : s)
            if (ch == '/' || ch == '\\' || ch == ':' || ch == ' ') ch = '_';
        return s;
    };
    auto write = [&](const std::string& path, const std::string& text) {
        if (FILE* f = std::fopen(path.c_str(), "wb")) {
            std::fwrite(text.data(), 1, text.size(), f);
            std::fclose(f);
        }
    };
    std::string cmd = "mkdir -p '" + dir + "/scripts' '" + dir + "/objects' '" + dir + "/rooms'";
    if (std::system(cmd.c_str()) != 0) return 1;
    std::string index;
    for (size_t k = 0; k < data.scripts.size(); ++k)
        if (data.scripts[k].exists) {
            write(dir + "/scripts/" + clean(data.scripts[k].name) + ".gml", data.scripts[k].source);
            index += std::to_string(k) + " " + data.scripts[k].name + "\n";
        }
    write(dir + "/scripts.txt", index);
    index.clear();
    for (size_t k = 0; k < data.objects.size(); ++k)
        if (data.objects[k].exists) index += std::to_string(k) + " " + data.objects[k].name + "\n";
    write(dir + "/objects.txt", index);
    index.clear();
    for (size_t k = 0; k < data.rooms.size(); ++k)
        if (data.rooms[k].exists) index += std::to_string(k) + " " + data.rooms[k].name + "\n";
    write(dir + "/rooms.txt", index);
    for (size_t k = 0; k < data.objects.size(); ++k) {
        auto& o = data.objects[k];
        if (!o.exists) continue;
        std::string text = "// object " + std::to_string(k) + " " + o.name + " parent=" +
                           (o.parentIndex >= 0 ? data.objects[o.parentIndex].name : std::string("-")) +
                           " sprite=" + std::to_string(o.spriteIndex) + " depth=" + std::to_string(o.depth) +
                           (o.persistent ? " persistent" : "") + "\n";
        for (auto& ev : o.events) {
            text += "\n// ===== event " + std::to_string(ev.type) + ":" + std::to_string(ev.sub) + "\n";
            for (auto& a : ev.actions) {
                if (a.libId == 1 && a.actionId == 603) text += a.params[0] + "\n";
                else text += "// action lib " + std::to_string(a.libId) + " id " + std::to_string(a.actionId) + " " + a.params[0] + "\n";
            }
        }
        write(dir + "/objects/" + clean(o.name) + ".gml", text);
    }
    for (size_t r = 0; r < data.rooms.size(); ++r) {
        if (!data.rooms[r].exists) continue;
        data.ensureRoom(static_cast<int>(r));
        auto& room = data.rooms[r];
        std::string text = "// room " + std::to_string(r) + " " + room.name + " " + std::to_string(room.width) + "x" +
                           std::to_string(room.height) + " speed " + std::to_string(room.speed) + "\n" + room.creationCode + "\n";
        for (auto& inst : room.instances)
            if (!inst.creationCode.empty())
                text += "\n// instance " + std::to_string(inst.id) + " " + data.objects[inst.object].name + "\n" + inst.creationCode + "\n";
        write(dir + "/rooms/" + clean(room.name) + ".gml", text);
    }
    std::printf("DUMPED %s\n", dir.c_str());
    return 0;
}

static int keyCode(const std::string& name) {
    static const std::map<std::string, int> names = {
        {"enter", 13}, {"return", 13}, {"esc", 27}, {"escape", 27}, {"space", 32}, {"left", 37}, {"up", 38},
        {"right", 39}, {"down", 40}, {"shift", 16}, {"ctrl", 17}, {"alt", 18}, {"backspace", 8}, {"tab", 9},
        {"pageup", 33}, {"pagedown", 34}, {"end", 35}, {"home", 36}, {"insert", 45}, {"delete", 46},
    };
    std::string lower;
    for (char ch : name) lower.push_back(static_cast<char>(std::tolower(static_cast<unsigned char>(ch))));
    auto it = names.find(lower);
    if (it != names.end()) return it->second;
    if (lower.size() >= 2 && lower[0] == 'f' && std::isdigit(static_cast<unsigned char>(lower[1])))
        return 111 + std::atoi(lower.c_str() + 1);
    if (lower.size() == 1 && std::isalpha(static_cast<unsigned char>(lower[0]))) return std::toupper(lower[0]);
    if (lower.size() == 1 && std::isdigit(static_cast<unsigned char>(lower[0]))) return lower[0];
    return std::atoi(name.c_str());
}

// Script driver. One command per line; game time only advances while no command is due.
//   wait N              let N frames (at 30 fps) of game time pass
//   press KEY [HOLD]    key down now, up after HOLD frames (default 2)
//   tap KEY [WAIT]      press KEY, then wait WAIT frames (default 8)
//   down KEY / up KEY   raw key state
//   type TEXT           character events (keyboard_string) plus key presses
//   click X Y           left click at window coordinates
//   mdown X Y / mup X Y / mmove X Y   left button down, up or a move at window coordinates
//                       (a finger on the screen: the button can stay down across commands)
//   until ROOM [N]      wait until the current room is ROOM (at most N frames, default 3000)
//   mash KEY ROOM [N]   tap KEY every 30 frames until the room is ROOM (at most N frames)
//   waitfor N GML       wait until the GML expression is true (at most N frames)
//   hold KEY[+KEY] N GML  hold the keys down until the GML expression is true (at most N frames)
//   mashfor KEY N GML   tap KEY every 15 frames until the GML expression is true (at most N frames)
//   talk N GML          answer every dialog or menu that waits for the player with Z until the GML
//                       expression is true (at most N frames); no key is pressed while the game runs
//   settle N [GML]      like talk, until the game has run 45 frames in a row without waiting for
//                       the player (a cutscene ended) and the optional GML expression is true
//   walk N OBJ X Y      steer the instance of OBJ to room position (X, Y) with the arrow keys,
//                       sidestepping when blocked (X and Y are GML without spaces; at most N frames)
//   pace N KEY1 KEY2 F GML  hold KEY1 and KEY2 in turn, F frames each, until the GML expression is
//                       true (at most N frames): walking up and down in tall grass, for example
//   chase N OBJ TARGET KEYS GML  steer OBJ to line up with TARGET (same row or column, 24 to 64 px
//                       away) facing it, and tap the attack KEYS (k1+k2+…, in turn) every 20 frames
//                       until the GML expression is true (at most N frames)
//   shot NAME           save a 3x PNG capture as OUT/NAME.png
//   snap / sheet NAME   keep the current frame / save the kept frames as a 2-column contact sheet
//   eval GML            run GML on a dummy instance and print what it returns
//   assert GML          evaluate a GML expression; a false result fails the run (exit code 4)
//   room / log / echo TEXT / quit
class Driver {
public:
    Driver(std::string path, bool follow, std::string out)
        : path_(std::move(path)), follow_(follow), out_(std::move(out)) {}

    std::atomic<bool> waitingForInput{false};
    int failures = 0;

    // Re-entrant: a command (eval) may run GML that waits inside sleep() or a dialog,
    // and the following commands then run from that wait.
    void pump(gm8::Game& g, gm8::ApplePlatform& platform, bool frameEnd) {
        deliver(g);
        if (g.isWaitingForInput()) freeFrames_ = 0;
        else if (frameEnd) ++freeFrames_;
        while (!g.isStopRequested()) {
            if (cond_) {
                gm8::Value v = g.runCode(cond_, g.dummy(), g.dummy(), -1, 0, -1);
                if (v.truthy() && (!condSettle_ || freeFrames_ >= 45)) {
                    std::printf("WAITFOR %s reached at %.0f ms\n", condText_.c_str(), g.nowMs());
                    endCondition(g);
                } else if (g.nowMs() < condDeadline_) {
                    if (steerMode_ && frameEnd && !g.isWaitingForInput()) steer(g);
                    if (condTalk_ && g.isWaitingForInput() && g.nowMs() >= nextMash_) {
                        key(g, 'Z', true, g.nowMs());
                        key(g, 'Z', false, g.nowMs() + 2 * kFrame);
                        nextMash_ = g.nowMs() + 6 * kFrame;
                    }
                    if (condMash_ && g.nowMs() >= nextMash_) {
                        key(g, condMash_, true, g.nowMs());
                        key(g, condMash_, false, g.nowMs() + 2 * kFrame);
                        nextMash_ = g.nowMs() + 15 * kFrame;
                    }
                    break;
                } else {
                    std::printf("WAITFOR-TIMEOUT %s (room %s)\n", condText_.c_str(), g.roomName(g.currentRoom()).c_str());
                    endCondition(g);
                    ++failures;
                }
            }
            if (!waitRoom_.empty()) {
                if (g.roomName(g.currentRoom()) == waitRoom_) {
                    std::printf("UNTIL %s reached at %.0f ms\n", waitRoom_.c_str(), g.nowMs());
                    waitRoom_.clear();
                    mashKey_ = 0;
                } else if (g.nowMs() < waitDeadline_) {
                    if (mashKey_ && g.nowMs() >= nextMash_) {
                        key(g, mashKey_, true, g.nowMs());
                        key(g, mashKey_, false, g.nowMs() + 2 * kFrame);
                        nextMash_ = g.nowMs() + 30 * kFrame;
                    }
                    break;
                } else {
                    std::printf("UNTIL-TIMEOUT %s (room %s)\n", waitRoom_.c_str(), g.roomName(g.currentRoom()).c_str());
                    waitRoom_.clear();
                    mashKey_ = 0;
                    ++failures;
                }
            }
            if (g.nowMs() < resumeAt_) break;
            std::string line;
            if (!nextLine(line)) {
                g.requestStop();
                break;
            }
            run(g, platform, line);
            std::fflush(stdout);
        }
    }

private:
    bool nextLine(std::string& line) {
        while (true) {
            if (!file_) file_ = std::fopen(path_.c_str(), "r");
            if (file_) {
                char buf[4096];
                std::fseek(file_, offset_, SEEK_SET);
                if (std::fgets(buf, sizeof buf, file_)) {
                    size_t len = std::strlen(buf);
                    if (len && buf[len - 1] == '\n') {
                        offset_ = std::ftell(file_);
                        buf[len - 1] = 0;
                        if (len > 1 && buf[len - 2] == '\r') buf[len - 2] = 0;
                        line = buf;
                        waitingForInput.store(false);
                        return true;
                    }
                    if (!follow_) {
                        offset_ = std::ftell(file_);
                        line = buf;
                        return true;
                    }
                }
            }
            if (!follow_) return false;
            waitingForInput.store(true);
            std::this_thread::sleep_for(std::chrono::milliseconds(40));
        }
    }

    void deliver(gm8::Game& g) {
        while (!scheduled_.empty() && scheduled_.begin()->first <= g.nowMs()) {
            g.pushInput(scheduled_.begin()->second);
            scheduled_.erase(scheduled_.begin());
        }
    }

    void key(gm8::Game& g, int code, bool down, double at) {
        gm8::HostInputEvent e;
        e.kind = down ? gm8::HostInputEvent::KeyDown : gm8::HostInputEvent::KeyUp;
        e.code = code;
        if (at <= g.nowMs()) g.pushInput(e);
        else scheduled_.insert({at, e});
    }

    static constexpr double kFrame = 1000.0 / 30.0;

    // ---- walk / chase: arrow-key steering, evaluated once per frame.
    double evalReal(gm8::Game& g, gm8::Code* code) {
        return code ? g.runCode(code, g.dummy(), g.dummy(), -1, 0, -1).real() : 0;
    }

    void setSteerKeys(gm8::Game& g, std::set<int> want) {
        for (int k : steerHeld_)
            if (!want.count(k)) key(g, k, false, g.nowMs());
        for (int k : want)
            if (!steerHeld_.count(k)) key(g, k, true, g.nowMs());
        steerHeld_ = std::move(want);
    }

    // Position expressions for an object: -1000000 when no instance exists.
    gm8::Code* positionOf(gm8::Game& g, const std::string& obj, const char* axis) {
        return g.compileCached("if (!instance_exists(" + obj + ")) return -1000000; return " + obj + "." + axis + ";", "steer");
    }

    void steer(gm8::Game& g) {
        if (steerMode_ == 3) {  // pace
            setSteerKeys(g, {paceKeys_[(paceFrame_++ / paceSpan_) % 2]});
            return;
        }
        double sx = evalReal(g, steerSelfX_), sy = evalReal(g, steerSelfY_);
        double tx = evalReal(g, steerTargetX_), ty = evalReal(g, steerTargetY_);
        if (sx <= -1000000 || tx <= -1000000) {
            setSteerKeys(g, {});
            return;
        }
        double dx = tx - sx, dy = ty - sy;
        const int right = 39, left = 37, down = 40, up = 38;
        std::set<int> want;
        bool attackNow = false;
        if (steerMode_ == 1) {  // walk
            if (dx > 2) want.insert(right);
            if (dx < -2) want.insert(left);
            if (dy > 2) want.insert(down);
            if (dy < -2) want.insert(up);
        } else {  // chase: line up on the nearer axis, keep at most 64 px away on the other one
            bool horizontal = std::abs(dx) >= std::abs(dy);
            double minor = horizontal ? dy : dx, major = horizontal ? dx : dy;
            if (std::abs(minor) > 6) want.insert(horizontal ? (minor > 0 ? down : up) : (minor > 0 ? right : left));
            if (std::abs(major) > 64) want.insert(horizontal ? (major > 0 ? right : left) : (major > 0 ? down : up));
            else if (std::abs(major) < 24 && std::abs(minor) <= 6)  // too close: back off
                want.insert(horizontal ? (major > 0 ? left : right) : (major > 0 ? up : down));
            if (want.empty()) {
                // In line and in range: face the target (one key held for a frame), then attack.
                want.insert(horizontal ? (major > 0 ? right : left) : (major > 0 ? down : up));
                attackNow = true;
            }
        }
        // Blocked for 6 frames: sidestep at right angles to the main direction for 12 frames.
        bool moved = std::abs(sx - lastX_) + std::abs(sy - lastY_) > 0.5;
        lastX_ = sx;
        lastY_ = sy;
        stuckFrames_ = moved || want.empty() || attackNow ? 0 : stuckFrames_ + 1;
        if (stuckFrames_ >= 6 && detour_ == 0) {
            detourSign_ = -detourSign_;
            bool horizontal = std::abs(dx) >= std::abs(dy);
            detourKey_ = horizontal ? (detourSign_ > 0 ? down : up) : (detourSign_ > 0 ? right : left);
            detour_ = 12;
            stuckFrames_ = 0;
        }
        if (detour_ > 0) {
            --detour_;
            want = {detourKey_};
            attackNow = false;
        }
        setSteerKeys(g, want);
        if (attackNow && !attackKeys_.empty() && g.nowMs() >= nextAttack_) {
            int k = attackKeys_[attackTurn_++ % attackKeys_.size()];
            key(g, k, true, g.nowMs() + kFrame);
            key(g, k, false, g.nowMs() + 3 * kFrame);
            nextAttack_ = g.nowMs() + 20 * kFrame;
        }
    }

    static std::vector<int> keyList(const std::string& keys) {
        std::vector<int> out;
        size_t from = 0;
        while (from <= keys.size()) {
            size_t plus = keys.find('+', from);
            std::string k = keys.substr(from, plus == std::string::npos ? std::string::npos : plus - from);
            if (!k.empty()) out.push_back(keyCode(k));
            if (plus == std::string::npos) break;
            from = plus + 1;
        }
        return out;
    }

    // waitfor / hold / mashfor: "N GML" after the command (and the keys).
    bool startCondition(gm8::Game& g, std::istringstream& args, double now) {
        double n = 0;
        args >> n;
        std::string expr;
        std::getline(args, expr);
        size_t p = expr.find_first_not_of(' ');
        expr = p == std::string::npos ? std::string() : expr.substr(p);
        if (expr.empty()) expr = "true";
        cond_ = g.compileCached("return (" + expr + ");", "waitfor");
        if (!cond_ || !cond_->ok) {
            std::printf("WAITFOR-ERROR %s\n", expr.c_str());
            cond_ = nullptr;
            ++failures;
            return false;
        }
        condText_ = expr;
        condDeadline_ = now + n * kFrame;
        return true;
    }

    void endCondition(gm8::Game& g) {
        for (int code : condHeld_) key(g, code, false, g.nowMs());
        condHeld_.clear();
        setSteerKeys(g, {});
        steerMode_ = 0;  // walk 1, chase 2, pace 3
        condMash_ = 0;
        condTalk_ = false;
        condSettle_ = false;
        cond_ = nullptr;
    }

    void run(gm8::Game& g, gm8::ApplePlatform& platform, const std::string& line) {
        std::istringstream in(line);
        std::string cmd;
        in >> cmd;
        if (cmd.empty() || cmd[0] == '#') return;
        std::string rest;
        std::getline(in, rest);
        size_t p = rest.find_first_not_of(' ');
        rest = p == std::string::npos ? std::string() : rest.substr(p);
        std::istringstream args(rest);
        double now = g.nowMs();
        if (cmd == "wait") {
            double n = 1;
            args >> n;
            resumeAt_ = now + n * kFrame;
        } else if (cmd == "press" || cmd == "tap") {
            std::string k;
            double hold = 2, after = 8;
            args >> k;
            if (cmd == "press") args >> hold;
            else args >> after;
            int code = keyCode(k);
            key(g, code, true, now);
            key(g, code, false, now + std::max(1.0, cmd == "tap" ? 2.0 : hold) * kFrame);
            if (cmd == "tap") resumeAt_ = now + after * kFrame;
        } else if (cmd == "down" || cmd == "up") {
            std::string k;
            args >> k;
            key(g, keyCode(k), cmd == "down", now);
        } else if (cmd == "type") {
            double t = now;
            for (char ch : rest) {
                gm8::HostInputEvent e;
                e.kind = gm8::HostInputEvent::Char;
                e.code = static_cast<unsigned char>(ch);
                scheduled_.insert({t, e});
                int code = std::isalpha(static_cast<unsigned char>(ch)) ? std::toupper(ch) : (ch == ' ' ? 32 : ch);
                key(g, code, true, t);
                key(g, code, false, t + kFrame);
                t += 3 * kFrame;
            }
            resumeAt_ = t;
        } else if (cmd == "mdown" || cmd == "mup" || cmd == "mmove") {
            gm8::HostInputEvent e;
            e.kind = cmd == "mdown" ? gm8::HostInputEvent::MouseDown
                   : cmd == "mup"   ? gm8::HostInputEvent::MouseUp
                                    : gm8::HostInputEvent::MouseMove;
            e.code = cmd == "mmove" ? 0 : 1;
            args >> e.x >> e.y;
            g.pushInput(e);
        } else if (cmd == "click") {
            double x = 0, y = 0;
            args >> x >> y;
            gm8::HostInputEvent e;
            e.kind = gm8::HostInputEvent::MouseDown;
            e.code = 1;
            e.x = x;
            e.y = y;
            g.pushInput(e);
            e.kind = gm8::HostInputEvent::MouseUp;
            scheduled_.insert({now + 2 * kFrame, e});
            resumeAt_ = now + 6 * kFrame;
        } else if (cmd == "until") {
            double n = 3000;
            args >> waitRoom_ >> n;
            waitDeadline_ = now + n * kFrame;
        } else if (cmd == "mash") {
            std::string k;
            double n = 6000;
            args >> k >> waitRoom_ >> n;
            mashKey_ = keyCode(k);
            nextMash_ = now;
            waitDeadline_ = now + n * kFrame;
        } else if (cmd == "waitfor") {
            startCondition(g, args, now);
        } else if (cmd == "hold") {
            std::string keys;
            args >> keys;
            if (startCondition(g, args, now)) {
                size_t from = 0;
                while (from <= keys.size()) {
                    size_t plus = keys.find('+', from);
                    std::string k = keys.substr(from, plus == std::string::npos ? std::string::npos : plus - from);
                    if (!k.empty()) {
                        condHeld_.push_back(keyCode(k));
                        key(g, condHeld_.back(), true, now);
                    }
                    if (plus == std::string::npos) break;
                    from = plus + 1;
                }
            }
        } else if (cmd == "talk" || cmd == "settle") {
            if (startCondition(g, args, now)) {
                condTalk_ = true;
                condSettle_ = cmd == "settle";
                freeFrames_ = 0;
                nextMash_ = now + 6 * kFrame;
            }
        } else if (cmd == "walk") {
            double n = 0;
            std::string obj, x, y;
            args >> n >> obj >> x >> y;
            std::istringstream cond(std::to_string(n) + " instance_exists(" + obj + ") && abs(" + obj + ".x - (" + x +
                                    ")) <= 3 && abs(" + obj + ".y - (" + y + ")) <= 3");
            if (startCondition(g, cond, now)) {
                steerMode_ = 1;
                steerSelfX_ = positionOf(g, obj, "x");
                steerSelfY_ = positionOf(g, obj, "y");
                steerTargetX_ = g.compileCached("return (" + x + ");", "walk");
                steerTargetY_ = g.compileCached("return (" + y + ");", "walk");
                stuckFrames_ = detour_ = 0;
            }
        } else if (cmd == "pace") {
            double n = 0, span = 30;
            std::string k1, k2;
            args >> n >> k1 >> k2 >> span;
            std::string rest2;
            std::getline(args, rest2);
            std::istringstream cond(std::to_string(n) + " " + rest2);
            if (startCondition(g, cond, now)) {
                steerMode_ = 3;
                paceKeys_[0] = keyCode(k1);
                paceKeys_[1] = keyCode(k2);
                paceSpan_ = std::max(1, static_cast<int>(span));
                paceFrame_ = 0;
            }
        } else if (cmd == "chase") {
            double n = 0;
            std::string obj, target, keys;
            args >> n >> obj >> target >> keys;
            std::string rest2;
            std::getline(args, rest2);
            std::istringstream cond(std::to_string(n) + " " + rest2);
            if (startCondition(g, cond, now)) {
                steerMode_ = 2;
                steerSelfX_ = positionOf(g, obj, "x");
                steerSelfY_ = positionOf(g, obj, "y");
                steerTargetX_ = positionOf(g, target, "x");
                steerTargetY_ = positionOf(g, target, "y");
                attackKeys_ = keyList(keys);
                attackTurn_ = 0;
                nextAttack_ = now;
                stuckFrames_ = detour_ = 0;
            }
        } else if (cmd == "mashfor") {
            std::string k;
            args >> k;
            if (startCondition(g, args, now)) {
                condMash_ = keyCode(k);
                nextMash_ = now;
            }
        } else if (cmd == "snap") {
            // Keeps the current frame for the next contact sheet.
            const gm8::Framebuffer& fb = g.framebuffer();
            if (sheet_.empty() || (fb.width == sheetW_ && fb.height == sheetH_)) {
                sheetW_ = fb.width;
                sheetH_ = fb.height;
                sheet_.push_back(fb.px);
            }
        } else if (cmd == "sheet") {
            // Two columns of the frames kept by snap, at 2x.
            if (sheet_.empty()) return;
            const int s = 2, cols = 2, gap = 4;
            int rows = static_cast<int>((sheet_.size() + cols - 1) / cols);
            int w = cols * (sheetW_ * s + gap), h = rows * (sheetH_ * s + gap);
            std::vector<uint32_t> img(static_cast<size_t>(w) * h, 0xFF808080u);
            for (size_t k = 0; k < sheet_.size(); ++k) {
                int ox = static_cast<int>(k % cols) * (sheetW_ * s + gap), oy = static_cast<int>(k / cols) * (sheetH_ * s + gap);
                for (int y = 0; y < sheetH_ * s; ++y)
                    for (int x = 0; x < sheetW_ * s; ++x)
                        img[static_cast<size_t>(oy + y) * w + ox + x] = sheet_[k][static_cast<size_t>(y / s) * sheetW_ + x / s];
            }
            std::string file = out_ + "/" + rest + ".png";
            gm8::writePNG(file, img.data(), w, h);
            std::printf("SHEET %s (%zu frames)\n", file.c_str(), sheet_.size());
            sheet_.clear();
        } else if (cmd == "shot") {
            const gm8::Framebuffer& fb = g.framebuffer();
            const int s = 3;
            std::vector<uint32_t> big(static_cast<size_t>(fb.width) * s * fb.height * s);
            for (int y = 0; y < fb.height * s; ++y)
                for (int x = 0; x < fb.width * s; ++x)
                    big[static_cast<size_t>(y) * fb.width * s + x] = fb.px[static_cast<size_t>(y / s) * fb.width + x / s];
            std::string file = out_ + "/" + rest + ".png";
            gm8::writePNG(file, big.data(), fb.width * s, fb.height * s);
            std::printf("SHOT %s room=%s t=%.0f\n", file.c_str(), g.roomName(g.currentRoom()).c_str(), now);
        } else if (cmd == "eval") {
            gm8::Code* code = g.compileCached(rest, "eval");
            gm8::Value v = g.runCode(code, g.dummy(), g.dummy(), -1, 0, -1);
            std::printf("EVAL %s => %s\n", rest.c_str(), v.isString() ? ("\"" + v.str() + "\"").c_str() : gm8::realToString(v.real()).c_str());
        } else if (cmd == "assert") {
            gm8::Code* code = g.compileCached("return (" + rest + ");", "assert");
            gm8::Value v = g.runCode(code, g.dummy(), g.dummy(), -1, 0, -1);
            bool ok = code && code->ok && v.truthy();
            if (!ok) ++failures;
            std::printf("%s %s\n", ok ? "ASSERT-PASS" : "ASSERT-FAIL", rest.c_str());
        } else if (cmd == "room") {
            std::printf("ROOM-NOW %s t=%.0f frame=%llu\n", g.roomName(g.currentRoom()).c_str(), now,
                        static_cast<unsigned long long>(g.frameCount()));
        } else if (cmd == "log") {
            auto lines = platform.recentLog();
            for (size_t k = logShown_ < lines.size() ? logShown_ : 0; k < lines.size(); ++k) std::printf("LOG %s\n", lines[k].c_str());
            logShown_ = lines.size();
        } else if (cmd == "stamp") {
            // Wall time and frames since the previous stamp (performance checks).
            double wall = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now().time_since_epoch()).count();
            uint64_t frames = g.frameCount();
            if (stampWall_ > 0 && frames > stampFrames_)
                std::printf("STAMP %s: %llu frames in %.0f ms (%.2f ms/frame) room=%s\n", rest.c_str(),
                            static_cast<unsigned long long>(frames - stampFrames_), wall - stampWall_,
                            (wall - stampWall_) / static_cast<double>(frames - stampFrames_), g.roomName(g.currentRoom()).c_str());
            stampWall_ = wall;
            stampFrames_ = frames;
        } else if (cmd == "echo") {
            std::printf("ECHO %s\n", rest.c_str());
        } else if (cmd == "quit") {
            g.requestStop();
        } else {
            std::printf("UNKNOWN-COMMAND %s\n", line.c_str());
        }
    }

    std::string path_;
    bool follow_;
    std::string out_;
    FILE* file_ = nullptr;
    long offset_ = 0;
    double resumeAt_ = 0;
    std::string waitRoom_;
    double waitDeadline_ = 0;
    int mashKey_ = 0;
    double stampWall_ = 0;
    uint64_t stampFrames_ = 0;
    double nextMash_ = 0;
    gm8::Code* cond_ = nullptr;
    std::string condText_;
    double condDeadline_ = 0;
    std::vector<int> condHeld_;
    int condMash_ = 0;
    bool condTalk_ = false;
    int steerMode_ = 0;  // 1 walk, 2 chase
    gm8::Code *steerSelfX_ = nullptr, *steerSelfY_ = nullptr, *steerTargetX_ = nullptr, *steerTargetY_ = nullptr;
    std::set<int> steerHeld_;
    std::vector<int> attackKeys_;
    size_t attackTurn_ = 0;
    double nextAttack_ = 0, lastX_ = 0, lastY_ = 0;
    int stuckFrames_ = 0, detour_ = 0, detourKey_ = 0, detourSign_ = 1;
    int paceKeys_[2] = {0, 0}, paceSpan_ = 30, paceFrame_ = 0;
    bool condSettle_ = false;
    int freeFrames_ = 0;
    std::multimap<double, gm8::HostInputEvent> scheduled_;
    size_t logShown_ = 0;
    std::vector<std::vector<uint32_t>> sheet_;
    int sheetW_ = 0, sheetH_ = 0;
};

// Where a game's files go: GML snippets on a game folder with a separate save folder.
static int runStorageSelfTest(const std::string& root, const std::string& fullDisk) {
    int failures = 0, checks = 0;
    auto check = [&](bool ok, const std::string& what) {
        ++checks;
        if (ok) return;
        ++failures;
        std::printf("STORAGE FAIL %s\n", what.c_str());
    };
    auto put = [](const std::string& path, const std::string& text) {
        [NSFileManager.defaultManager createDirectoryAtPath:@(path.substr(0, path.find_last_of('/')).c_str())
                                withIntermediateDirectories:YES attributes:nil error:nil];
        std::ofstream(path, std::ios::binary) << text;
    };
    auto get = [](const std::string& path) {
        std::ifstream f(path, std::ios::binary);
        return f ? std::string(std::istreambuf_iterator<char>(f), {}) : std::string("<none>");
    };
    // One launch of the game: its own object, as after closing and opening the app.
    auto play = [&](const std::string& game, const std::string& save, const std::string& gml, int* failed = nullptr) {
        gm8::ApplePlatform platform("", false);
        gm8::Game g(std::unique_ptr<gm8::GameData>(new gm8::GameData()), platform, game, save);
        g.setHeadless(true);
        g.onWriteFailure = [&](const std::string&, int code) { if (failed) *failed = code; };
        gm8::Code* code = g.compileCached(gml, "storage");
        gm8::Value v;
        try {
            v = g.runCode(code, g.dummy(), g.dummy(), -1, 0, -1);
        } catch (...) {
            return std::string("<exception>");
        }
        return v.isString() ? v.str() : gm8::realToString(v.real());
    };
    const std::string game = root + "/Juego", save = root + "/UserData";
    const std::string slot = "data\\partidas\\slot1.sav";
    const std::string readSlot = "f = file_text_open_read('" + slot + "'); if (f < 0) return 'nada'; s = file_text_read_string(f); file_text_close(f); return s;";
    auto writeSlot = [&](const std::string& text) {
        return "f = file_text_open_write('" + slot + "'); file_text_write_string(f, '" + text + "'); file_text_close(f); return 1;";
    };
    put(game + "/Data/Partidas/slot1.sav", "del juego");
    put(game + "/Data/config.ini", "volumen=5");
    put(game + "/Data/lista.txt", "uno");

    check(play(game, save, readSlot) == "del juego", "a save inside the game folder is read");
    play(game, save, writeSlot("nueva"));
    check(get(game + "/Data/Partidas/slot1.sav") == "del juego", "the game folder is not written");
    check(get(save + "/Data/Partidas/slot1.sav") == "nueva", "the save goes to the save folder, same layout");
    check(play(game, save, readSlot) == "nueva", "the player's save wins in the next launch");
    check(play(game, save, "f = file_text_open_read(working_directory + '\\data\\partidas\\slot1.sav'); s = file_text_read_string(f); file_text_close(f); return s;") == "nueva",
          "a path built from working_directory reaches the save folder");
    check(play(game, save, "f = file_text_open_read('/var/mobile/otro/Documents/ImportedGames/Juego/data/partidas/slot1.sav'); if (f < 0) return 'nada'; s = file_text_read_string(f); file_text_close(f); return s;") == "nueva",
          "a path kept from another device finds the file");

    play(game, save, "f = file_text_open_append('data\\lista.txt'); file_text_write_string(f, '+dos'); file_text_close(f); return 1;");
    play(game, save, "f = file_text_open_append('data\\lista.txt'); file_text_write_string(f, '+tres'); file_text_close(f); return 1;");
    check(get(save + "/Data/lista.txt") == "uno+dos+tres" && get(game + "/Data/lista.txt") == "uno", "append continues the game's own file");
    play(game, save, "f = file_bin_open('data\\config.ini', 1); file_bin_seek(f, 8); file_bin_write_byte(f, 57); file_bin_close(f); return 1;");
    check(get(save + "/Data/config.ini") == "volumen=9" && get(game + "/Data/config.ini") == "volumen=5", "a binary change continues the game's own file");

    play(game, save, "file_delete('" + slot + "'); return 1;");
    check(play(game, save, "return file_exists('" + slot + "');") == "0", "a deleted save does not come back from the game folder");
    check(play(game, save, readSlot) == "nada", "nor can it be read");
    check(get(game + "/Data/Partidas/slot1.sav") == "del juego", "deleting leaves the game folder alone");
    play(game, save, writeSlot("otra vez"));
    check(play(game, save, readSlot) == "otra vez", "a deleted name can be saved again");

    play(game, save, "file_copy('" + slot + "', 'data\\partidas\\copia.sav'); file_rename('data\\partidas\\copia.sav', 'data\\partidas\\slot2.sav'); return 1;");
    check(get(save + "/Data/Partidas/slot2.sav") == "otra vez" && get(save + "/Data/Partidas/copia.sav") == "<none>", "copy and rename stay in the save folder");
    play(game, save, "file_rename('data\\config.ini', 'data\\viejo.ini'); return 1;");
    check(play(game, save, "return string(file_exists('data\\config.ini')) + string(file_exists('data\\viejo.ini'));") == "01", "renaming a file of the game folder");
    play(game, save, "file_rename('data\\lista.txt', '" + slot + "'); return 1;");
    check(play(game, save, readSlot) == "otra vez", "rename never replaces a save");

    play(game, save, "directory_create('perfiles'); return 1;");
    check(play(game, save, "return directory_exists('perfiles') + directory_exists('data\\partidas') * 10;") == "11", "folders of both places");
    play(game, save, "f = file_text_open_write('nueva\\carpeta\\a.sav'); file_text_write_string(f, 'x'); file_text_close(f); return 1;");
    check(get(save + "/nueva/carpeta/a.sav") == "x", "a save in a folder the import lost");
    play(game, save, "f = file_text_open_write('partida \xF1.sav'); file_text_write_string(f, 'x'); file_text_close(f); return 1;");
    check(get(save + "/partida ñ.sav") == "x", "a save with an accented name");
    play(game, save, "f = file_text_open_write('..\\..\\fuera.sav'); file_text_write_string(f, 'x'); file_text_close(f); return 1;");
    check(get(save + "/fuera.sav") == "x" && get(root + "/fuera.sav") == "<none>", "never above the game folder");
    play(game, save, "score = 41; game_save('rapida.gm8sav'); return 1;");
    check(get(save + "/rapida.gm8sav") != "<none>" && get(game + "/rapida.gm8sav") == "<none>", "game_save");

    // Interrupted while saving: opened for writing and never finished.
    play(game, save, "f = file_text_open_write('" + slot + "'); file_text_write_string(f, 'a med'); return 1;");
    check(play(game, save, readSlot) == "otra vez", "a save cut halfway keeps the previous one");

    // Without a save folder everything stays in the game folder, as before.
    const std::string alone = root + "/Solo";
    put(alone + "/data/partidas/slot1.sav", "vieja");
    play(alone, "", writeSlot("junto al juego"));
    check(get(alone + "/data/partidas/slot1.sav") == "junto al juego", "without a save folder");

    if (!fullDisk.empty()) {
        const std::string tight = fullDisk + "/UserData";
        play(game, tight, writeSlot("a salvo"));
        play(game, tight, "f = file_text_open_append('registro.txt'); file_text_write_string(f, 'linea'); file_text_close(f); return 1;");
        { std::ofstream filler(fullDisk + "/relleno", std::ios::binary); std::string block(1 << 16, 'x'); while (filler.write(block.data(), static_cast<std::streamsize>(block.size())).flush()) {} }
        { std::ofstream filler(fullDisk + "/relleno2", std::ios::binary); while (filler.put('x').flush()) {} }
        int code = 0, appendCode = 0;
        play(game, tight, "s = string_repeat('x', 300000); f = file_text_open_write('" + slot + "'); file_text_write_string(f, s); file_text_close(f); return 1;", &code);
        play(game, tight, "s = string_repeat('x', 300000); f = file_text_open_append('registro.txt'); file_text_write_string(f, s); file_text_close(f); return 1;", &appendCode);
        check(play(game, tight, readSlot) == "a salvo", "a full disk keeps the previous save");
        check(get(tight + "/registro.txt") == "linea", "a full disk leaves an appended file as it was");
        check(code == ENOSPC && appendCode == ENOSPC, "a full disk is reported");
    }
    std::printf("STORAGE %s %d/%d\n", failures ? "FAIL" : "PASS", checks - failures, checks);
    return failures ? 1 : 0;
}

// Games keep their records or their progress in the Game End event: it runs once whenever the
// game closes in order, and never over something left halfway.
static int runGameEndSelfTest(const std::string& root) {
    int failures = 0, checks = 0;
    auto check = [&](bool ok, const std::string& what) {
        ++checks;
        if (ok) return;
        ++failures;
        std::printf("GAME-END FAIL %s\n", what.c_str());
    };
    // Plays a one-room game whose object runs `step` in each step and `end` in Game End, and
    // returns what it left in fin.txt. `stopAt` is the frame where the player leaves.
    auto play = [&](const std::string& step, const std::string& end, uint64_t stopAt = 0, double* took = nullptr) {
        std::unique_ptr<gm8::GameData> data(new gm8::GameData());
        gm8::Object object;
        object.name = "control";
        object.exists = true;
        for (auto& event : {std::make_tuple(0, 0, std::string("n = 0;")), std::make_tuple(3, 0, step), std::make_tuple(7, 3, end)}) {
            gm8::EventHandler handler;
            handler.type = std::get<0>(event);
            handler.sub = std::get<1>(event);
            gm8::Action action;
            action.libId = 1;
            action.actionId = 603;
            action.appliesTo = -1;
            action.params[0] = std::get<2>(event);
            handler.actions.push_back(action);
            object.events.push_back(handler);
        }
        data->objects.push_back(object);
        gm8::Room room;
        room.name = "sala";
        room.exists = room.loaded = true;
        gm8::RoomInstance instance;
        instance.id = 100001;
        room.instances.push_back(instance);
        data->rooms.push_back(room);
        data->roomOrder.push_back(0);
        [NSFileManager.defaultManager removeItemAtPath:@(root.c_str()) error:nil];
        [NSFileManager.defaultManager createDirectoryAtPath:@((root + "/UserData").c_str())
                                withIntermediateDirectories:YES attributes:nil error:nil];
        gm8::ApplePlatform platform("", false);
        gm8::Game g(std::move(data), platform, root + "/Juego", root + "/UserData");
        g.setHeadless(false);
        std::atomic<bool> done{false};
        std::thread player;
        g.onFrame = [&](uint64_t frame, gm8::Game& game) {
            if (stopAt && frame == stopAt && !player.joinable()) {
                // From another thread and while the next step runs, as the app does.
                player = std::thread([&] {
                    std::this_thread::sleep_for(std::chrono::milliseconds(60));
                    game.requestStop();
                });
            }
        };
        std::thread watchdog([&] {
            for (int k = 0; k < 1000 && !done; ++k) std::this_thread::sleep_for(std::chrono::milliseconds(10));
            if (!done) g.requestStop();
        });
        auto started = std::chrono::steady_clock::now();
        g.run();
        if (took) *took = std::chrono::duration<double>(std::chrono::steady_clock::now() - started).count();
        done = true;
        if (player.joinable()) player.join();
        watchdog.join();
        std::ifstream f(root + "/UserData/fin.txt", std::ios::binary);
        return f ? std::string(std::istreambuf_iterator<char>(f), {}) : std::string("<none>");
    };
    const std::string write = "f = file_text_open_append('fin.txt'); file_text_write_string(f, 'fin'); file_text_close(f);";
    const std::string busy = "n += 1; for (i = 0; i < 40000; i += 1) k = i;";

    check(play("n += 1; if (n == 3) game_end();", write) == "fin", "the game's own way out runs Game End once");
    check(play("n += 1; if (n == 3) { game_end(); game_end(); }", write + " game_end();") == "fin", "closing twice runs it once");
    check(play(busy, write, 2) == "fin", "leaving from the app runs it once, after the step it was in");
    check(play("n += 1; if (n == 3) show_error('roto', true);", write) == "<none>", "a game that fails does not save over its progress");
    check(play("n += 1; sleep(20);", write + " sleep(20);", 2) == "fin", "a game that sleeps in every step gets it too");
    double took = 0;
    check(play("n += 1; if (n == 3) while (true) k = n;", write, 2, &took) == "<none>" && took < 2, "a step that never ends does not hold the exit");
    check(play("n += 1; if (n == 3) while (true) sleep(1);", write, 2, &took) == "<none>" && took < 2, "nor does one that waits");
    check(play("n += 1; if (n == 3) game_end();", write + " while (true) k = n;", 2, &took) == "fin" && took < 5, "a Game End that never ends does not hold it either");
    std::printf("GAME-END %s %d/%d\n", failures ? "FAIL" : "PASS", checks - failures, checks);
    return failures ? 1 : 0;
}

int main(int argc, char** argv) {
    std::setvbuf(stdout, nullptr, _IOLBF, 0);  // a run stopped from outside keeps its output
    @autoreleasepool {
        for (int i = 1; i < argc; ++i)
            if (std::string(argv[i]) == "--selftest") return runSelfTest();
        for (int i = 1; i + 1 < argc; ++i)
            if (std::string(argv[i]) == "--storage-selftest") {
                std::string full;
                for (int k = 1; k + 1 < argc; ++k)
                    if (std::string(argv[k]) == "--full-disk") full = argv[k + 1];
                return runStorageSelfTest(argv[i + 1], full);
            }
        for (int i = 1; i + 1 < argc; ++i)
            if (std::string(argv[i]) == "--game-end-selftest") return runGameEndSelfTest(argv[i + 1]);
        for (int i = 1; i + 1 < argc; ++i)
            if (std::string(argv[i]) == "--particle-shapes") return dumpParticleShapes(argv[i + 1]);
        for (int i = 1; i + 2 < argc; ++i)
            if (std::string(argv[i]) == "--midi-selftest") {
                std::string report;
                bool ok = gm8::midiSelfTest(argv[i + 1], argv[i + 2], report);
                std::printf("%sMIDI-SELFTEST %s\n", report.c_str(), ok ? "PASS" : "FAIL");
                return ok ? 0 : 1;
            }
        std::string exe, dir, saveDir, out = ".", expectRoom, script;
        uint64_t frames = 300, shotEvery = 0;
        bool realtime = false, compileAll = false, follow = false;
        std::string dumpDir;
        long seed = -1;
        std::multimap<double, std::pair<int, bool>> keys;  // game time (ms) → (key, down)
        for (int i = 1; i < argc; ++i) {
            std::string a = argv[i];
            auto next = [&]() -> std::string { return i + 1 < argc ? argv[++i] : std::string(); };
            if (a == "--exe") exe = next();
            else if (a == "--dir") dir = next();
            else if (a == "--save-dir") saveDir = next();
            else if (a == "--frames") frames = std::strtoull(next().c_str(), nullptr, 10);
            else if (a == "--shot-every") shotEvery = std::strtoull(next().c_str(), nullptr, 10);
            else if (a == "--out") out = next();
            else if (a == "--expect-room") expectRoom = next();
            else if (a == "--realtime") realtime = true;
            else if (a == "--compile-all") compileAll = true;
            else if (a == "--dump-gml") dumpDir = next();
            else if (a == "--script") script = next();
            else if (a == "--follow") follow = true;
            else if (a == "--seed") seed = std::strtol(next().c_str(), nullptr, 10);
            else if (a == "--keys") {
                // "120:13,180:90" presses key for 2 frames at each frame number
                std::string spec = next();
                size_t p = 0;
                while (p < spec.size()) {
                    size_t comma = spec.find(',', p);
                    std::string item = spec.substr(p, comma == std::string::npos ? std::string::npos : comma - p);
                    size_t colon = item.find(':');
                    if (colon != std::string::npos) {
                        double f = std::strtod(item.substr(0, colon).c_str(), nullptr);
                        int k = std::atoi(item.substr(colon + 1).c_str());
                        double t = f * 1000.0 / 30.0;  // frame number at 30 fps → game time
                        keys.insert({t, {k, true}});
                        keys.insert({t + 120.0, {k, false}});
                    }
                    if (comma == std::string::npos) break;
                    p = comma + 1;
                }
            }
        }
        if (exe.empty()) {
            std::fprintf(stderr, "usage: gm8-headless --exe Game.exe [--frames N] [--out dir]\n");
            return 2;
        }
        if (char* resolved = realpath(exe.c_str(), nullptr)) {  // working_directory must be absolute
            exe = resolved;
            std::free(resolved);
        }
        if (dir.empty()) {
            size_t slash = exe.find_last_of('/');
            dir = slash == std::string::npos ? "." : exe.substr(0, slash);
        }
        std::string error;
        auto data = gm8::GameData::load(exe, error);
        if (!data) {
            std::fprintf(stderr, "LOAD-FAIL %s\n", error.c_str());
            return 1;
        }
        gm8::ApplePlatform platform("", false);
        gm8::Game game(std::move(data), platform, dir, saveDir);
        if (compileAll) return runCompileAll(game);
        if (!dumpDir.empty()) return dumpGML(game.data(), dumpDir);
        game.setHeadless(!realtime);
        if (seed >= 0) game.setSeed(static_cast<uint32_t>(seed));
        game.setMaxFrames(script.empty() ? frames : 0);
        std::unique_ptr<Driver> driver(script.empty() ? nullptr : new Driver(script, follow, out));
        int lastRoom = -2;
        std::vector<std::string> visited;
        auto feedInput = [&](gm8::Game& g, bool frameEnd) {
            while (!keys.empty() && keys.begin()->first <= g.nowMs()) {
                gm8::HostInputEvent e;
                e.kind = keys.begin()->second.second ? gm8::HostInputEvent::KeyDown : gm8::HostInputEvent::KeyUp;
                e.code = keys.begin()->second.first;
                g.pushInput(e);
                keys.erase(keys.begin());
            }
            if (driver) driver->pump(g, platform, frameEnd);
        };
        std::atomic<uint64_t> progress{0};
        std::atomic<bool> finished{false};
        game.onIdle = [&](gm8::Game& g) {
            progress.fetch_add(1);
            feedInput(g, false);
        };
        std::thread watchdog([&] {
            uint64_t last = 0;
            int stuck = 0;
            while (!finished.load()) {
                std::this_thread::sleep_for(std::chrono::milliseconds(500));
                uint64_t now = progress.load();
                bool waiting = driver && driver->waitingForInput.load();
                stuck = (now == last && !waiting) ? stuck + 1 : 0;
                last = now;
                if (stuck == 20) {
                    std::printf("STUCK at frame %llu in room %s; GML stack:\n",
                                static_cast<unsigned long long>(game.frameCount()),
                                game.roomName(game.currentRoom()).c_str());
                    for (auto* name : game.codeStack) std::printf("  %s\n", name ? name->c_str() : "?");
                    std::fflush(stdout);
                    game.requestStop();
                }
            }
        });
        game.onFrame = [&](uint64_t frame, gm8::Game& g) {
            progress.fetch_add(1);
            if (g.currentRoom() != lastRoom) {
                lastRoom = g.currentRoom();
                visited.push_back(g.roomName(lastRoom));
                std::printf("ROOM frame=%llu t=%.0f %s\n", static_cast<unsigned long long>(frame), g.nowMs(),
                            g.roomName(lastRoom).c_str());
                std::fflush(stdout);
            }
            feedInput(g, true);
            if (shotEvery && frame % shotEvery == 0) {
                const gm8::Framebuffer& fb = g.framebuffer();
                char name[64];
                std::snprintf(name, sizeof name, "/frame-%05llu.png", static_cast<unsigned long long>(frame));
                gm8::writePNG(out + name, fb.px.data(), fb.width, fb.height);
            }
        };
        NSDate* start = [NSDate date];
        game.run();
        finished.store(true);
        watchdog.join();
        double secs = -[start timeIntervalSinceNow];
        const gm8::Framebuffer& fb = game.framebuffer();
        gm8::writePNG(out + "/final.png", fb.px.data(), fb.width, fb.height);
        for (auto& line : platform.recentLog()) std::printf("LOG %s\n", line.c_str());
        std::printf("DONE frames=%llu room=%s seconds=%.2f size=%dx%d\n",
                    static_cast<unsigned long long>(game.frameCount()), game.roomName(game.currentRoom()).c_str(), secs,
                    fb.width, fb.height);
        if (driver && driver->failures) {
            std::printf("SCRIPT FAIL (%d failed checks)\n", driver->failures);
            return 4;
        }
        if (!expectRoom.empty()) {
            bool seen = false;
            for (auto& r : visited) seen = seen || r == expectRoom;
            std::printf(seen ? "EXPECT-ROOM PASS %s\n" : "EXPECT-ROOM FAIL %s\n", expectRoom.c_str());
            return seen ? 0 : 3;
        }
        return 0;
    }
}
