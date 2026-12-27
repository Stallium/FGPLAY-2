// FGplay GameMaker 8 runtime — the game's files, in two layers (see GMFiles.h).
#include "GMFiles.h"

#include <cctype>
#include <cerrno>
#include <cstdint>
#include <cstdio>
#include <dirent.h>
#include <fcntl.h>
#include <strings.h>
#include <sys/stat.h>
#include <unistd.h>

namespace gm8 {
namespace {

bool isRegular(const std::string& path) {
    struct stat st;
    return stat(path.c_str(), &st) == 0 && S_ISREG(st.st_mode);
}

bool isFolder(const std::string& path) {
    struct stat st;
    return stat(path.c_str(), &st) == 0 && S_ISDIR(st.st_mode);
}

// The entry of `folder` called `name`, ignoring case as Windows does. Empty if none.
std::string entryNamed(const std::string& folder, const std::string& name) {
    struct stat st;
    if (stat((folder + "/" + name).c_str(), &st) == 0) return name;
    std::string found;
    if (DIR* d = opendir(folder.c_str())) {
        while (dirent* e = readdir(d)) {
            if (strcasecmp(e->d_name, name.c_str()) == 0) {
                found = e->d_name;
                break;
            }
        }
        closedir(d);
    }
    return found;
}

bool readFile(const std::string& path, std::string& out) {
    FILE* f = std::fopen(path.c_str(), "rb");
    if (!f) return false;
    out.clear();
    char buffer[65536];
    size_t got;
    while ((got = std::fread(buffer, 1, sizeof buffer, f)) > 0) out.append(buffer, got);
    bool ok = std::ferror(f) == 0;
    std::fclose(f);
    return ok;
}

bool writeAll(int fd, const std::string& data) {
    size_t done = 0;
    while (done < data.size()) {
        ssize_t n = ::write(fd, data.data() + done, data.size() - done);
        if (n < 0) {
            if (errno == EINTR) continue;
            return false;
        }
        done += static_cast<size_t>(n);
    }
    return true;
}

bool makeFolders(const std::string& root, const std::string& path) {
    for (size_t slash = path.find('/', root.size() + 1); slash != std::string::npos; slash = path.find('/', slash + 1)) {
        std::string folder = path.substr(0, slash);
        if (mkdir(folder.c_str(), 0755) != 0 && errno != EEXIST) return false;
    }
    return true;
}

// GML strings are Windows ANSI (cp1252); file names here are UTF-8 and any other byte is refused.
std::string fileName(const std::string& text) {
    static const uint16_t high[32] = {
        0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F,
        0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178};
    bool utf8 = true;
    for (size_t i = 0; i < text.size() && utf8;) {
        unsigned char c = static_cast<unsigned char>(text[i++]);
        int more = c < 0x80 ? 0 : (c >> 5) == 6 ? 1 : (c >> 4) == 14 ? 2 : (c >> 3) == 30 ? 3 : -1;
        if (more < 0) utf8 = false;
        for (; more > 0 && utf8; --more, ++i) utf8 = i < text.size() && (static_cast<unsigned char>(text[i]) >> 6) == 2;
    }
    if (utf8) return text;
    std::string out;
    for (char ch : text) {
        unsigned int c = static_cast<unsigned char>(ch);
        if (c >= 0x80 && c < 0xA0) c = high[c - 0x80];
        if (c < 0x80) {
            out += static_cast<char>(c);
        } else if (c < 0x800) {
            out += static_cast<char>(0xC0 | (c >> 6));
            out += static_cast<char>(0x80 | (c & 0x3F));
        } else {
            out += static_cast<char>(0xE0 | (c >> 12));
            out += static_cast<char>(0x80 | ((c >> 6) & 0x3F));
            out += static_cast<char>(0x80 | (c & 0x3F));
        }
    }
    return out;
}

void trimSlash(std::string& path) {
    while (path.size() > 1 && path.back() == '/') path.pop_back();
}

// `path` below `root`, without a leading slash; false when it is somewhere else.
bool below(const std::string& root, const std::string& path, std::string& rest) {
    if (root.empty() || path.compare(0, root.size(), root) != 0) return false;
    if (path.size() > root.size() && path[root.size()] != '/') return false;
    rest = path.substr(root.size());
    return true;
}

} // namespace

GameFiles::GameFiles(std::string gameDirectory, std::string saveDirectory)
    : gameDir_(std::move(gameDirectory)), saveDir_(std::move(saveDirectory)) {
    trimSlash(gameDir_);
    trimSlash(saveDir_);
    if (saveDir_ == gameDir_) saveDir_.clear();
    if (!layered()) return;
    mkdir(saveDir_.c_str(), 0755);
    std::string list;
    if (readFile(saveDir_ + "/" + kDeletedList, list)) {
        for (size_t start = 0; start < list.size();) {
            size_t end = list.find('\n', start);
            if (end == std::string::npos) end = list.size();
            if (end > start) deleted_.insert(list.substr(start, end - start));
            start = end + 1;
        }
    }
}

// Windows-style path → path below the game folder.
std::string GameFiles::relative(const std::string& gmPath) const {
    std::string p = gmPath;
    for (char& ch : p)
        if (ch == '\\') ch = '/';
    // A path built from working_directory: ours in UTF-8, the rest in the game's ANSI.
    std::string rest;
    if (below(gameDir_, p, rest) || below(saveDir_, p, rest)) return fileName(rest);
    p = fileName(p);
    // Absolute Windows paths: keep the part after the game directory name if possible.
    if (p.size() >= 2 && p[1] == ':') {
        size_t data = p.find("/data/");
        return data != std::string::npos ? p.substr(data + 1) : p.substr(p.find_last_of('/') + 1);
    }
    if (p.empty() || p[0] != '/') return p;
    // A path kept in a save from another device, or from before the app moved: the part
    // that exists in this game.
    for (size_t slash = 0; slash != std::string::npos; slash = p.find('/', slash + 1)) {
        std::string tail = p.substr(slash + 1);
        struct stat st;
        if (tail.empty()) break;
        if (stat((gameDir_ + "/" + tail).c_str(), &st) == 0) return tail;
        if (layered() && stat((saveDir_ + "/" + tail).c_str(), &st) == 0) return tail;
    }
    return p;
}

GameFiles::Location GameFiles::locate(const std::string& gmPath) const {
    std::string p = relative(gmPath);
    Location at{gameDir_, saveDir_, {}};
    size_t pos = 0;
    while (pos <= p.size()) {
        size_t slash = p.find('/', pos);
        std::string comp = p.substr(pos, slash == std::string::npos ? std::string::npos : slash - pos);
        pos = slash == std::string::npos ? p.size() + 1 : slash + 1;
        if (comp.empty() || comp == ".") continue;
        if (comp == "..") {
            if (at.key.empty()) continue;  // never above the game folder
            at.game.erase(at.game.find_last_of('/'));
            if (layered()) at.save.erase(at.save.find_last_of('/'));
            size_t last = at.key.find_last_of('/');
            at.key.erase(last == std::string::npos ? 0 : last);
            continue;
        }
        std::string gameName = entryNamed(at.game, comp);
        std::string saveName = layered() ? entryNamed(at.save, comp) : std::string();
        // A new entry takes the name the game folder already uses.
        if (saveName.empty()) saveName = gameName.empty() ? comp : gameName;
        if (gameName.empty()) gameName = comp;
        at.game += "/" + gameName;
        if (layered()) at.save += "/" + saveName;
        if (!at.key.empty()) at.key += '/';
        for (char ch : comp) at.key += static_cast<char>(std::tolower(static_cast<unsigned char>(ch)));
    }
    return at;
}

bool GameFiles::isDeleted(const std::string& key) const { return deleted_.count(key) != 0; }

bool GameFiles::markDeleted(const std::string& key) {
    std::string list;
    for (const auto& entry : deleted_) list += entry + "\n";
    list += key + "\n";
    if (!replaceFile(saveDir_ + "/" + kDeletedList, list)) return false;
    deleted_.insert(key);
    return true;
}

std::string GameFiles::readPath(const std::string& gmPath) const {
    Location at = locate(gmPath);
    if (!layered()) return at.game;
    struct stat st;
    if (stat(at.save.c_str(), &st) == 0 || isDeleted(at.key)) return at.save;
    return at.game;
}

bool GameFiles::isFile(const std::string& gmPath) const { return isRegular(readPath(gmPath)); }

bool GameFiles::isDirectory(const std::string& gmPath) const {
    Location at = locate(gmPath);
    return isFolder(at.game) || (layered() && isFolder(at.save));
}

bool GameFiles::read(const std::string& gmPath, std::string& out) const { return readFile(readPath(gmPath), out); }

bool GameFiles::prepareWrite(const Location& at, std::string& path) {
    path = layered() ? at.save : at.game;
    if (!layered() || makeFolders(saveDir_, path)) return true;
    lastError_ = errno;
    return false;
}

// Writes beside the file and swaps it in: an app closed halfway or a full disk leaves the
// previous save instead of half of the new one.
bool GameFiles::replaceFile(const std::string& path, const std::string& data) {
    std::string temporary = path + ".fgplay-new";
    int fd = ::open(temporary.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) {
        lastError_ = errno;
        return false;
    }
    bool ok = writeAll(fd, data) && fsync(fd) == 0;
    if (!ok) lastError_ = errno;
    if (::close(fd) != 0 && ok) {
        lastError_ = errno;
        ok = false;
    }
    if (ok && std::rename(temporary.c_str(), path.c_str()) != 0) {
        lastError_ = errno;
        ok = false;
    }
    if (!ok) ::unlink(temporary.c_str());
    return ok;
}

bool GameFiles::write(const std::string& gmPath, const std::string& data) {
    Location at = locate(gmPath);
    std::string path;
    return !at.key.empty() && prepareWrite(at, path) && replaceFile(path, data);
}

bool GameFiles::append(const std::string& gmPath, const std::string& data) {
    Location at = locate(gmPath);
    std::string path;
    if (at.key.empty() || !prepareWrite(at, path)) return false;
    if (layered() && !isRegular(path)) {
        // First change to a file of the game folder: it continues from there.
        std::string all;
        if (!isDeleted(at.key)) readFile(at.game, all);
        return replaceFile(path, all + data);
    }
    int fd = ::open(path.c_str(), O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd < 0) {
        lastError_ = errno;
        return false;
    }
    off_t before = lseek(fd, 0, SEEK_END);
    bool ok = writeAll(fd, data);
    if (!ok) {
        lastError_ = errno;
        if (before >= 0) (void)ftruncate(fd, before);
    }
    ::close(fd);
    return ok;
}

bool GameFiles::remove(const std::string& gmPath) {
    Location at = locate(gmPath);
    if (at.key.empty()) return false;
    if (!layered()) return std::remove(at.game.c_str()) == 0;
    bool inSave = isRegular(at.save), inGame = isRegular(at.game) && !isDeleted(at.key);
    // Listed first: closed in between, the file is gone rather than back to an old copy.
    if (inGame && !markDeleted(at.key)) return false;
    if (inSave && ::unlink(at.save.c_str()) != 0) return false;
    return inSave || inGame;
}

bool GameFiles::rename(const std::string& from, const std::string& to) {
    struct stat st;
    if (stat(readPath(to).c_str(), &st) == 0) return false;
    if (!layered()) return std::rename(locate(from).game.c_str(), locate(to).game.c_str()) == 0;
    Location source = locate(from), target = locate(to);
    if (source.key.empty() || target.key.empty()) return false;
    std::string path;
    if (isRegular(source.save) && !isRegular(source.game)) {
        return prepareWrite(target, path) && std::rename(source.save.c_str(), path.c_str()) == 0;
    }
    return copy(from, to) && remove(from);
}

bool GameFiles::copy(const std::string& from, const std::string& to) {
    std::string data;
    return read(from, data) && write(to, data);
}

bool GameFiles::makeDirectory(const std::string& gmPath) {
    Location at = locate(gmPath);
    std::string path;
    if (at.key.empty() || !prepareWrite(at, path)) return false;
    return mkdir(path.c_str(), 0755) == 0;
}

} // namespace gm8
