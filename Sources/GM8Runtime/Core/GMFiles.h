// FGplay GameMaker 8 runtime — the game's files, in two layers.
//
// A game reads and writes next to its executable. Its own folder is only read here:
// everything it writes goes to a separate save folder with the same layout, which wins
// over the game folder when both hold a file. A game folder can then be replaced or
// deleted without touching anything the player did.
//
// Files of the game folder that the game deletes are listed in kDeletedList inside the
// save folder, so they stay deleted (a listed file the game writes again is read from the
// save folder like any other). Without a save folder there is a single layer: the
// game folder is read and written, as the original runner does.
#pragma once

#include <set>
#include <string>

namespace gm8 {

class GameFiles {
public:
    static constexpr const char* kDeletedList = ".fgplay-deleted";

    GameFiles(std::string gameDirectory, std::string saveDirectory);

    /// Host path a GameMaker path is read from, whether or not the file exists.
    std::string readPath(const std::string& gmPath) const;
    bool isFile(const std::string& gmPath) const;
    bool isDirectory(const std::string& gmPath) const;

    bool read(const std::string& gmPath, std::string& out) const;
    /// Replaces the whole file. The previous content stays if it cannot be written.
    bool write(const std::string& gmPath, const std::string& data);
    /// Adds to the end, creating the file if needed. Leaves the file as it was on failure.
    bool append(const std::string& gmPath, const std::string& data);
    bool remove(const std::string& gmPath);
    /// Fails if the destination exists, like GameMaker's file_rename.
    bool rename(const std::string& from, const std::string& to);
    bool copy(const std::string& from, const std::string& to);
    bool makeDirectory(const std::string& gmPath);

    /// errno of the last write that failed (ENOSPC when the storage is full).
    int lastError() const { return lastError_; }

private:
    /// One GameMaker path in both layers. `key` identifies it in the deleted list.
    struct Location {
        std::string game, save, key;
    };
    Location locate(const std::string& gmPath) const;
    std::string relative(const std::string& gmPath) const;
    bool layered() const { return !saveDir_.empty(); }
    bool isDeleted(const std::string& key) const;
    bool markDeleted(const std::string& key);
    /// The path to write, with its folders created in the save layer.
    bool prepareWrite(const Location& at, std::string& path);
    bool replaceFile(const std::string& path, const std::string& data);

    std::string gameDir_, saveDir_;
    std::set<std::string> deleted_;
    int lastError_ = 0;
};

} // namespace gm8
