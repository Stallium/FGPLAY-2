#include "config.h"
#include "filesystem/filesystemImpl.h"
#include <physfs.h>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <sstream>
#include <stdexcept>

namespace fs = std::filesystem;
static std::string managed, userData;
static std::vector<std::string> logs;
static int assertions = 0;
extern "C" const char *mkxp_getManagedConfigDir() { return managed.c_str(); }
extern "C" const char *mkxp_getUserDataDirectory() { return userData.c_str(); }
extern "C" void mkxp_debugLog(const char *, const char *, const char *msg) { logs.emplace_back(msg); }

// Platform adapters only: the tested Config/INI/encoding and PhysicsFS
// are the production implementations. All writes stay in the supplied fixture.
namespace filesystemImpl {
bool fileExists(const char *p) { return fs::exists(p); }
std::string contentsOfFileAsString(const char *p) {
    std::ifstream f(p); std::stringstream s; s << f.rdbuf(); return s.str();
}
bool setCurrentDirectory(const char *p) { std::error_code e; fs::current_path(p, e); return !e; }
std::string getCurrentDirectory() { return fs::current_path().string(); }
std::string normalizePath(const char *p, bool, bool absolute) {
    return (absolute ? fs::absolute(p) : fs::path(p)).lexically_normal().string();
}
}
static void require(bool condition, const std::string &msg) {
    if (!condition) throw std::runtime_error(msg);
    ++assertions; std::cout << "PASS " << msg << "\n";
}
static bool logged(const std::string &text) {
    for (auto &line : logs) if (line.find(text) != std::string::npos) return true;
    return false;
}
static void write(const fs::path &p, const std::string &text) {
    fs::create_directories(p.parent_path()); std::ofstream(p) << text;
}
static fs::path setup(const fs::path &root, const char *name) {
    auto p = root / name; fs::create_directories(p / "patch");
    fs::create_directories(p / "managed"); fs::create_directories(p / "state");
    write(p / "Game.ini", "[Game]\nTitle=Patch fixture\nLibrary=RGSS102E.dll\nScripts=Data/Scripts.rxdata\n");
    return p;
}
static Config read(const fs::path &p, const std::string &config) {
    fs::current_path(p); managed = (p / "managed").string(); userData = (p / "state").string();
    write(p / "mkxp.json", config); logs.clear();
    char name[] = "patch-fixture"; char *args[] = {name}; Config c; c.read(1, args); return c;
}
static std::string asset(const Config &c, const fs::path &root) {
    if (!PHYSFS_init("patch-fixture")) throw std::runtime_error("PHYSFS_init");
    // Same appendToPath=1 and order as SharedState/FileSystem::addPath.
    for (auto &overlay : c.patchPaths)
        if (!PHYSFS_mount(overlay.c_str(), nullptr, 1)) throw std::runtime_error("overlay mount " + overlay);
    if (!PHYSFS_mount(root.c_str(), nullptr, 1)) throw std::runtime_error("root mount");
    PHYSFS_File *f = PHYSFS_openRead("Graphics/probe.txt");
    if (!f) throw std::runtime_error("probe open");
    char buf[128]; auto n = PHYSFS_readBytes(f, buf, sizeof(buf)); PHYSFS_close(f); PHYSFS_deinit();
    if (n < 0) throw std::runtime_error("probe read"); return std::string(buf, size_t(n));
}
int main(int argc, char **argv) {
    try {
        if (argc != 3) return 2;
        const fs::path root = fs::absolute(argv[1]), fixture = fs::absolute(argv[2]);
        fs::create_directories(root);
        const std::string real = filesystemImpl::contentsOfFileAsString(fixture.c_str());
        auto p = setup(root, "real-config");
        write(p / "Graphics/probe.txt", "BASE_ASSET");
        auto c = read(p, real);
        require(c.patchPaths == std::vector<std::string>{fs::canonical(p / "patch").string()}, "real Rejuvenation 14 config resolves empty patch directory as overlay");
        require(c.patches.empty(), "empty overlay is not counted as a script-rule file");
        require(c.raw["patches"].as_array().empty() && c.raw["patchPaths"].as_array().size() == 1, "System.CONFIG exposes effective in-memory routes");
        require(filesystemImpl::contentsOfFileAsString((p / "mkxp.json").c_str()) == real, "on-disk real configuration remains byte-identical");
        require(asset(c, p) == "BASE_ASSET", "empty overlay mounts and falls through to game asset");
        write(p / "patch/Graphics/probe.txt", "PATCH_ASSET");
        require(asset(c, p) == "PATCH_ASSET", "actual PhysicsFS resolves loose overlay before base asset");

        p = setup(root, "mixed");
        write(p / "first/Graphics/probe.txt", "FIRST");
        write(p / "patch/Graphics/probe.txt", "PATCH");
        write(p / "second/Graphics/probe.txt", "SECOND");
        write(p / "Graphics/probe.txt", "BASE_ASSET");
        write(p / "rules.json", "{rpgm:[{key:'BASE',value:'BASE!'}]}");
        fs::create_directory_symlink(p / "first", p / "first-alias");
        fs::create_directory_symlink(p / "patch", p / "patch-alias");
        fs::create_symlink(p / "rules.json", p / "rules-alias.json");
        c = read(p, "{patchPaths:['first','first-alias','patch'],patches:['patch','patch-alias','second','rules.json','./rules.json','rules-alias.json']}");
        require(c.patchPaths == std::vector<std::string>{"first", "patch", fs::canonical(p / "second").string()}, "canonical dedup preserves explicit-first and converted-directory order");
        require(c.patches == std::vector<std::string>{"rules.json"}, "canonical JSON aliases load only once");
        require(asset(c, p) == "FIRST", "first explicit overlay retains real PhysicsFS priority");
        fs::remove(p / "first/Graphics/probe.txt");
        require(asset(c, p) == "PATCH", "earlier explicit patch overlay beats later converted directory");
        require(logged("script rewrite rules are not supported, ignoring rules.json"), "a script rule file is reported as unused");
        c = read(p, "{patches:['patch','second']}");
        require(asset(c, p) == "PATCH", "converted overlays retain their own first-occurrence priority");

        for (const char *entry : {"bad.json", "missing.json", "patch.zip"}) {
            p = setup(root, entry);
            if (std::string(entry) != "missing.json") write(p / entry, "invalid patch content");
            c = read(p, std::string("{patches:['patch','") + entry + "']}");
            require(c.patches == std::vector<std::string>{entry} && c.patchPaths.size() == 1, std::string(entry) + " stays a reported non-overlay entry alongside the overlay");
        }

        p = setup(root, "boundary");
        auto outside = root / "boundary-outside";
        write(outside / "Graphics/probe.txt", "OUTSIDE");
        fs::create_directory_symlink(outside, p / "outside-link");
        c = read(p, "{patches:['outside-link']}");
        require(c.patchPaths.empty() && c.patches.size() == 1, "outside symlink and prefix sibling are not auto-admitted overlays");
        require(logged("outside game root"), "outside directory has a specific diagnostic");
        c = read(p, "{patches:['../boundary-outside']}");
        require(c.patchPaths.empty() && logged("outside game root"), "parent traversal directory is not an automatic overlay");
        c = read(p, "{patchPaths:['outside-link'],patches:[]}");
        require(c.patchPaths == std::vector<std::string>{"outside-link"} && asset(c, p) == "OUTSIDE", "explicit patchPaths contract still accepts an outside directory");

        p = setup(root, "game-folder");
        write(p / "game/Game.ini", "[Game]\nTitle=Subgame\nLibrary=RGSS102E.dll\nScripts=Data/Scripts.rxdata\n");
        fs::create_directories(p / "game/patch");
        c = read(p, "{gameFolder:'game',patches:['patch']}");
        require(c.patchPaths == std::vector<std::string>{fs::canonical(p / "game/patch").string()}, "classification uses effective gameFolder after cwd change");

        std::cout << "PASS " << assertions << " behavioral assertions (real Config/INI/Encoding/PhysicsFS)\n";
        return 0;
    } catch (const std::exception &e) { std::cerr << "FAIL " << e.what() << "\n"; return 1; }
}
