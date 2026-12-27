// FGplay GameMaker 8 runtime — game data read from a GameMaker 8.0 executable.
#pragma once

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

namespace gm8 {

struct Settings {
    bool fullscreen = false;
    bool interpolatePixels = false;
    bool dontDrawBorder = false;
    bool displayCursor = true;
    int scaling = -1;
    bool allowResize = false;
    uint32_t clearColour = 0;
    bool escCloseGame = true;
    bool treatCloseAsEsc = true;
    bool f4Fullscreen = true;
    bool f5SaveF6Load = true;
    bool f9Screenshot = true;
    bool showErrorMessages = true;
    bool zeroUninitializedVars = false;
};

// Per-frame collision mask. `bits` holds one byte per pixel (0/1).
struct CollisionMask {
    int width = 0, height = 0;
    int left = 0, right = 0, top = 0, bottom = 0;
    std::vector<uint8_t> bits;
};

// Pixels are BGRA8, row major, matching the GameMaker on-disk layout.
struct Frame {
    int width = 0, height = 0;
    std::vector<uint32_t> pixels;
};

struct Sprite {
    std::string name;
    bool exists = false;
    int xorigin = 0, yorigin = 0;
    std::vector<Frame> frames;
    std::vector<CollisionMask> masks;  // 1 entry, or one per frame
    bool perFrameMasks = false;
    // Lazily decoded payload (points into the decrypted executable).
    const uint8_t* zdata = nullptr;
    size_t zlen = 0;
    bool loaded = false;
};

struct Background {
    std::string name;
    bool exists = false;
    Frame image;
    const uint8_t* zdata = nullptr;
    size_t zlen = 0;
    bool loaded = false;
};

struct Sound {
    std::string name;
    bool exists = false;
    int kind = 0;           // 0 normal, 1 background music, 2 3D, 3 multimedia
    std::string extension;  // ".wav", ".mid", ".mp3" ...
    std::string sourcePath;
    std::vector<uint8_t> data;
    double volume = 1.0;
    double pan = 0.0;
    bool preload = true;
    const uint8_t* zdata = nullptr;
    size_t zlen = 0;
    bool loaded = false;
};

struct PathPoint { double x, y, speed; };
struct Path {
    std::string name;
    bool exists = false;
    bool smooth = false;
    bool closed = false;
    int precision = 4;
    std::vector<PathPoint> points;
};

struct Script {
    std::string name;
    bool exists = false;
    std::string source;
};

struct Font {
    std::string name;
    bool exists = false;
    std::string sysName;
    int size = 0;
    bool bold = false, italic = false;
    int rangeStart = 32, rangeEnd = 127;
    // 256 glyphs × {x, y, w, h, offset, advance}
    std::vector<int32_t> glyphs;
    int mapWidth = 0, mapHeight = 0;
    std::vector<uint8_t> alpha;
    // Sprite fonts (font_add_sprite): one coloured image per character from rangeStart;
    // the glyph table then gives the drawn part of each image.
    std::vector<Frame> images;
};

struct Action {
    int libId = 0, actionId = 0, kind = 0;
    bool relativeAllowed = false, isCondition = false, appliesToSomething = false;
    int execType = 0;
    std::string fnName, fnCode;
    int paramCount = 0;
    int paramTypes[8] = {0};
    int appliesTo = -1;
    bool relative = false;
    std::string params[8];
    bool invert = false;
};

struct EventHandler {
    int type = 0, sub = 0;
    std::vector<Action> actions;
};

struct Object {
    std::string name;
    bool exists = false;
    int spriteIndex = -1;
    bool solid = false;
    bool visible = true;
    int depth = 0;
    bool persistent = false;
    int parentIndex = -1;
    int maskIndex = -1;
    std::vector<EventHandler> events;
};

struct Timeline {
    std::string name;
    bool exists = false;
    std::vector<std::pair<int, std::vector<Action>>> moments;
};

struct RoomBackground {
    bool visible = false, foreground = false;
    int index = -1;
    int x = 0, y = 0;
    bool tileH = true, tileV = true;
    int hspeed = 0, vspeed = 0;
    bool stretch = false;
};

struct RoomView {
    bool visible = false;
    int viewX = 0, viewY = 0, viewW = 640, viewH = 480;
    int portX = 0, portY = 0, portW = 640, portH = 480;
    int hborder = 32, vborder = 32, hspeed = -1, vspeed = -1;
    int follow = -1;
};

struct RoomInstance {
    int x = 0, y = 0, object = 0, id = 0;
    std::string creationCode;
};

struct RoomTile {
    int x = 0, y = 0, background = -1;
    int tileX = 0, tileY = 0, width = 0, height = 0;
    int depth = 0, id = 0;
};

struct Room {
    std::string name;
    bool exists = false;
    std::string caption;
    int width = 640, height = 480, speed = 30;
    bool persistent = false;
    uint32_t colour = 0;
    bool clearScreen = true;
    std::string creationCode;
    RoomBackground backgrounds[8];
    bool viewsEnabled = false;
    RoomView views[8];
    std::vector<RoomInstance> instances;
    std::vector<RoomTile> tiles;
    const uint8_t* zdata = nullptr;
    size_t zlen = 0;
    bool loaded = false;
};

struct Constant { std::string name, expression; };

class GameData {
public:
    // Parses a GameMaker 8.0 executable. Returns nullptr and fills `error` on failure.
    static std::unique_ptr<GameData> load(const std::string& exePath, std::string& error);
    // Quick check used by importers: does this file look like a GM8.0 game?
    static bool isGM80Executable(const std::string& exePath, int* versionOut = nullptr);

    int version = 800;
    bool pro = false;
    uint32_t gameId = 0;
    Settings settings;
    std::vector<Constant> constants;
    std::vector<Sound> sounds;
    std::vector<Sprite> sprites;
    std::vector<Background> backgrounds;
    std::vector<Path> paths;
    std::vector<Script> scripts;
    std::vector<Font> fonts;
    std::vector<Timeline> timelines;
    std::vector<Object> objects;
    std::vector<Room> rooms;
    std::vector<int> roomOrder;
    std::vector<std::string> libraryInitCode;
    int lastInstanceId = 100000;
    int lastTileId = 10000000;

    void ensureSprite(int index);
    void ensureBackground(int index);
    void ensureSound(int index);
    void ensureRoom(int index);

private:
    std::vector<uint8_t> exe_;
};

// Builds collision masks from frame alpha. bboxMode: 0 automatic, 1 full image, 2 manual.
// shape: 0 precise, 1 rectangle, 2 disk, 3 diamond.
void buildCollisionMasks(Sprite& s, bool separate, int tolerance, int bboxMode, int left, int top,
                         int right, int bottom, int shape);

// Decodes a standalone .gmspr sprite file (as written by GameMaker 8 "Save Sprite").
bool loadGmsprFile(const std::string& path, Sprite& out, std::string& error);

// zlib helpers shared by the runtime.
bool inflateAll(const uint8_t* data, size_t len, std::vector<uint8_t>& out);

} // namespace gm8
