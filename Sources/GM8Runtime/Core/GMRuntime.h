// FGplay GameMaker 8 runtime — game state, instances, interpreter and host interface.
#pragma once

#include <atomic>
#include <deque>
#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <random>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

#include "GMCompiler.h"
#include "GMData.h"
#include "GMFiles.h"
#include "GMParticles.h"
#include "GMRender.h"
#include "GMValue.h"

namespace gm8 {

// Special instance identifiers.
constexpr int kSelf = -1, kOther = -2, kAll = -3, kNoone = -4, kGlobal = -5, kLocal = -7;

// Event types.
enum EventType {
    EvCreate = 0, EvDestroy = 1, EvAlarm = 2, EvStep = 3, EvCollision = 4, EvKeyboard = 5,
    EvMouse = 6, EvOther = 7, EvDraw = 8, EvKeyPress = 9, EvKeyRelease = 10, EvTrigger = 11,
    EvTypeCount = 12
};

// Host services implemented per platform (Apple: ImageIO, AVFoundation).
class Platform {
public:
    virtual ~Platform() = default;
    // Decodes BMP/PNG/GIF/JPG into BGRA frames (animated GIFs yield several frames).
    virtual bool decodeImageFile(const std::string& path, std::vector<Frame>& frames) = 0;
    virtual void soundLoad(int id, const std::string& path, const std::vector<uint8_t>& data,
                           const std::string& extension, int kind) = 0;
    virtual void soundPlay(int id, bool loop, double volume) = 0;
    virtual void soundStop(int id) = 0;
    virtual void soundStopAll() = 0;
    virtual bool soundIsPlaying(int id) = 0;
    virtual void soundSetVolume(int id, double volume) = 0;
    virtual void soundGlobalVolume(double volume) = 0;
    virtual void soundFade(int id, double volume, int milliseconds) { (void)milliseconds; soundSetVolume(id, volume); }
    virtual void presentFrame(const uint32_t* bgra, int width, int height) = 0;
    virtual void log(const std::string& message) = 0;
    // Rasterizes a system font (GameMaker point size at 96 dpi) for the cp1252 characters
    // [first, last]: the default font and font_add. Returns false when unavailable.
    virtual bool rasterizeFont(const std::string& name, double size, bool bold, bool italic, int first, int last,
                               Font& out) {
        (void)name; (void)size; (void)bold; (void)italic; (void)first; (void)last; (void)out;
        return false;
    }
    // The game waits for typed text (get_string): the host may show an on-screen keyboard.
    virtual void textInputRequested(bool active) { (void)active; }
};

struct Var {
    Value v;
    std::unique_ptr<std::unordered_map<uint32_t, Value>> arr;
    Value get(int i, int j) const;
    void set(int i, int j, const Value& val);
};
using VarMap = std::unordered_map<int, Var>;

struct Instance {
    int id = 0;
    int objectIndex = 0;
    bool destroyed = false;
    bool active = true;
    uint64_t order = 0;
    double x = 0, y = 0, xprevious = 0, yprevious = 0, xstart = 0, ystart = 0;
    double hspeed = 0, vspeed = 0, speed = 0, direction = 0;
    double friction = 0, gravity = 0, gravityDirection = 270;
    int spriteIndex = -1, maskIndex = -1;
    double imageIndex = 0, imageSpeed = 1, imageXscale = 1, imageYscale = 1, imageAngle = 0, imageAlpha = 1;
    int imageBlend = 0xFFFFFF;
    double depth = 0;
    bool visible = true, solid = false, persistent = false;
    double alarm[12];
    int pathIndex = -1;
    double pathPosition = 0, pathPositionPrevious = 0, pathSpeed = 0, pathScale = 1, pathOrientation = 0;
    int pathEndAction = 0;
    double pathXStart = 0, pathYStart = 0;
    int timelineIndex = -1;
    double timelinePosition = 0, timelineSpeed = 1;
    bool timelineRunning = false, timelineLoop = false;
    VarMap vars;

    Instance() { for (double& a : alarm) a = -1; }
    void setHVSpeed(double h, double v);
    void setSpeedDirection(double s, double d);
};

struct Ctx {
    Instance* self = nullptr;
    Instance* other = nullptr;
    Var* locals = nullptr;
    Value* args = nullptr;
    int argc = 0;
    Value ret;
    int eventType = -1, eventSub = 0, eventObject = -1;
};

enum class Flow : uint8_t { Normal, Break, Continue, Exit };

// Thrown to unwind the interpreter when the host stops the game.
struct GameQuit {};
// Recoverable GML runtime error (GM8 shows a dialog and continues).
struct GMLError : std::runtime_error {
    explicit GMLError(const std::string& m) : std::runtime_error(m) {}
};

struct RoomBackgroundState {
    bool visible = false, foreground = false;
    int index = -1;
    double x = 0, y = 0;
    bool htiled = true, vtiled = true;
    double xscale = 1, yscale = 1;
    double hspeed = 0, vspeed = 0;
    int blend = 0xFFFFFF;
    double alpha = 1;
};

struct ViewState {
    bool visible = false;
    double xview = 0, yview = 0, wview = 640, hview = 480;
    double xport = 0, yport = 0, wport = 640, hport = 480;
    double angle = 0;
    double hborder = 32, vborder = 32, hspeed = -1, vspeed = -1;
    int object = -1;
};

struct TileState {
    int id = 0;
    int background = -1;
    double x = 0, y = 0;
    int left = 0, top = 0, width = 0, height = 0;
    double depth = 0;
    double xscale = 1, yscale = 1;
    bool visible = true;
    int blend = 0xFFFFFF;
    double alpha = 1;
};

struct RoomState {
    int index = -1;
    int width = 640, height = 480, speed = 30;
    bool persistent = false;
    std::string caption;
    uint32_t colour = 0;
    bool showColour = true;
    RoomBackgroundState backgrounds[8];
    bool viewsEnabled = false;
    ViewState views[8];
    std::vector<TileState> tiles;
    std::vector<std::unique_ptr<Instance>> instances;  // stored instances for persistent rooms
};

struct CompiledAction {
    const Action* action = nullptr;
    std::unique_ptr<Code> code;
    bool compiled = false;
};

struct EventChain {
    int object = -1;  // object owning the handler (may be a parent)
    std::vector<CompiledAction>* actions = nullptr;
};

struct FileHandle {
    bool open = false;
    int mode = 0;  // 0 read, 1 write, 2 append, 3 binary
    std::string path;  // as the game wrote it
    std::vector<std::string> lines;  // text read
    size_t line = 0;
    size_t col = 0;
    std::string writeBuffer;
    std::vector<uint8_t> bin;
    size_t binPos = 0;
    bool binDirty = false;
};

struct InputState {
    bool down[256] = {};
    bool pressed[256] = {};
    bool released[256] = {};
    bool mouseDown[4] = {};
    bool mousePressed[4] = {};
    bool mouseReleased[4] = {};
    double mouseX = 0, mouseY = 0;  // window coordinates
    int lastKey = 0;
    int lastChar = 0;
    int currentKey = 0;
    std::string keyboardString;
    int mouseLastButton = 0;
};

struct HostInputEvent {
    enum Kind : uint8_t { KeyDown, KeyUp, MouseDown, MouseUp, MouseMove, Char } kind;
    int code = 0;
    double x = 0, y = 0;
};

class Game : public CompileEnv {
public:
    // With a save directory the game folder is only read: what the game writes goes there
    // (see GMFiles.h). Empty: everything stays in the game folder.
    Game(std::unique_ptr<GameData> data, Platform& platform, std::string gameDirectory,
         std::string saveDirectory = std::string());
    ~Game() override;

    // Runs the game loop on the calling thread until the game ends or stop() is called.
    void run();
    // Thread-safe host controls.
    void requestStop();
    bool isStopRequested() const { return stop_.load(); }
    // While paused no new key reaches the game, and the ones held are let go.
    void setPaused(bool paused);
    bool isPaused() const { return paused_.load(); }
    void pushInput(const HostInputEvent& e);
    void setFastForward(double factor) { speedFactor_.store(factor < 1 ? 1 : factor); }
    // Headless mode: no real-time waits, sleep() only advances the clock.
    void setHeadless(bool headless) {
        headless_ = headless;
        if (headless) randSeed_ = 1;  // reproducible runs
    }
    bool isHeadless() const { return headless_; }
    void setMaxFrames(uint64_t n) { maxFrames_ = n; }
    uint64_t frameCount() const { return frameCount_; }
    // Steps per second the game asks for (room_speed), at normal speed. Any thread.
    int stepRate() const { return stepRate_.load(); }
    int currentRoom() const { return room_.index; }
    std::string roomName(int index) const;
    const Framebuffer& framebuffer() const { return fb_; }
    std::function<void(uint64_t frame, Game& game)> onFrame;
    // Called while the game waits inside sleep()/keyboard_wait (headless input scheduling).
    std::function<void(Game& game)> onIdle;
    // A file of the game could not be written: the game goes on as if it had been saved.
    // `errnoCode` is ENOSPC when the storage is full. Called on the game thread.
    std::function<void(const std::string& gmPath, int errnoCode)> onWriteFailure;
    // Names of the GML code currently executing (diagnostics; innermost last).
    std::vector<const std::string*> codeStack;

    // CompileEnv
    int symbol(const std::string& name) override;
    int builtinVar(const std::string& name) override;
    bool constant(const std::string& name, Value& out) override;
    const BuiltinFunction* function(const std::string& name) override;
    int script(const std::string& name) override;

    // ---- interpreter (GMInterpreter.cpp)
    Flow exec(Node* n, Ctx& c);
    Value eval(Node* n, Ctx& c);
    Value callScript(int index, Ctx& caller, const Value* args, int argc);
    Value runCode(Code* code, Instance* self, Instance* other, int evType, int evSub, int evObject,
                  const Value* args = nullptr, int argc = 0);
    Code* compileCached(const std::string& source, const std::string& name);

    // ---- instances (GMGame.cpp)
    Instance* findInstance(int id);
    Instance* createInstance(double x, double y, int object, int forcedId = -1, bool runCreate = true);
    void destroyInstance(Instance* inst, bool runEvent = true);
    bool objectIsA(int object, int ancestor) const;
    // Collects targets for an id/object/special value (snapshot, skips destroyed).
    void targets(double who, Ctx& c, std::vector<Instance*>& out);
    Instance* firstTarget(double who, Ctx& c);
    int instanceCount(int object);
    void instancesOf(int object, std::vector<Instance*>& out);
    std::vector<Instance*>& allInstances() { return live_; }
    std::vector<Instance*>& allInstancesIncludingInactive() { return live_; }
    void changeInstanceObject(Instance* inst, int object);

    // ---- events
    void addObjectEvent(int object, int type, int sub, const std::string& code);
    void clearObjectEvent(int object, int type, int sub);
    void setObjectParent(int object, int parent);
    void runEvent(Instance* inst, Instance* other, int type, int sub);
    bool hasEvent(int object, int type, int sub);
    void runInherited(Ctx& c);
    void performEvent(Ctx& c, Instance* target, int type, int sub, bool asObject = false, int object = -1);

    // ---- rooms
    void gotoRoom(int index) { pendingRoom_ = index; }
    void restartGame() { pendingRestart_ = true; }
    void endGame() { pendingEnd_ = true; }
    // After a fatal error: ends without the Game End event.
    void abortGame() { aborted_ = pendingEnd_ = true; }
    // game_save writes at once; game_load takes effect at the end of the step (GMSaveState.cpp).
    bool saveState(const std::string& gmPath);
    bool loadState(const std::string& gmPath);
    void requestLoad(const std::string& gmPath) { pendingLoad_ = gmPath; }
    void writeVars(void* writer, const VarMap& vars);
    void readVars(void* reader, VarMap& vars);
    RoomState& room() { return room_; }
    void drawScreen();  // full redraw (draw events included) into the framebuffer
    void present();
    // The host takes input from the first picture on, so a game that waits for the player
    // before drawing anything shows its still empty window first, as on Windows.
    void showFirstPicture();
    void sleepMs(double ms);
    int processHostInput();
    // io_handle(): pumps host input; yields briefly when nothing arrived so busy-wait loops stay cheap.
    void ioHandle();
    // Inside GML loops, screen_redraw(), screen_refresh() and sleep() also let pending key
    // and button releases through. Dialog and menu loops call io_handle() only while no key
    // is held, so a key that reads as held (a tap whose release waits for the next poll, or
    // a key let go during the loop) would otherwise never be released and the loop would
    // repeat the last key forever. `presented`: the call drew a frame.
    void pumpInputFromLoop(bool presented);
    void waitForKey(bool mouse = false);
    // True while GML blocks waiting for the player: keyboard_wait()/mouse_wait(), or (headless
    // runs only) a loop that polls the keyboard with io_handle(), as dialogs and menus do.
    bool isWaitingForInput() const { return waitingForKey_ || polling_; }

    // ---- variables
    Value getField(Instance* inst, int sym, int i, int j);
    void setField(Instance* inst, int sym, int i, int j, const Value& v);
    Value getGlobal(int sym, int i, int j);
    void setGlobal(int sym, int i, int j, const Value& v);
    Value getBuiltin(int id, Instance* inst, int i, Ctx& c);
    void setBuiltin(int id, Instance* inst, int i, const Value& v, Ctx& c);
    bool isGlobalvar(int sym) const { return sym < static_cast<int>(globalvarFlags_.size()) && globalvarFlags_[sym]; }
    void declareGlobalvar(int sym);
    const std::string& symbolName(int sym) const { return symbolNames_[sym]; }

    int callDepth = 0;
    bool windowFullscreen = true;
    double regionScale = 0;
    std::string clipboard;
    void soundPlay(int index, bool loop);
    bool soundReplace(int index, const std::string& gmPath, int kind);
    std::unordered_set<int> hoveredInstances;
    Instance* dummy() { return &dummy_; }

    // ---- utilities
    void warnOnce(const std::string& key, const std::string& message);
    void error(const std::string& message);
    // Host path to read a GameMaker path from. Writes go through writeFile/gameFiles().
    std::string resolvePath(const std::string& gmPath) const { return gameFiles_.readPath(gmPath); }
    GameFiles& gameFiles() { return gameFiles_; }
    bool writeFile(const std::string& gmPath, const std::string& data);
    void reportWriteFailure(const std::string& gmPath);
    double nowMs() const;
    // Delphi's linear congruential generator, as used by GameMaker 8 (random_set_seed is reproducible).
    uint32_t nextRandom() { randSeed_ = randSeed_ * 0x08088405u + 1u; return randSeed_; }
    double randomUnit() { return nextRandom() / 4294967296.0; }
    void setSeed(uint32_t seed) { randSeed_ = seed; }
    uint32_t seed() const { return randSeed_; }
    void checkStop();
    void collisionBox(Instance* inst, double x, double y, double& l, double& t, double& r, double& b, bool& ok);
    bool instancesCollide(Instance* a, double ax, double ay, Instance* b);
    bool pointInInstance(Instance* inst, double px, double py);
    bool rectInInstance(Instance* inst, double l, double t, double r, double b, bool precise);
    bool lineInInstance(Instance* inst, double x1, double y1, double x2, double y2, bool precise);
    Sprite* sprite(int index);
    Background* background(int index);
    // Game font by index; -1 or an invalid index is GameMaker's default font (Arial 12).
    Font* fontAsset(int index);
    Font* defaultFont();
    int addFont(Font&& f);
    // Modal dialog over the last frame (GMDialogs.cpp). Returns the chosen button, or
    // `cancelButton` (-1 if none) for Escape. With `input`, edits that text.
    int modalDialog(const std::string& text, const std::vector<std::string>& buttons, int defaultButton,
                    int cancelButton, std::string* input = nullptr, bool vertical = false);
    Font* dialogFont();
    void loadSoundIfNeeded(int index);
    int addSprite(Sprite&& s);
    int addBackground(Background&& b);
    void drawInstanceDefault(Instance* inst);

    GameData& data() { return *data_; }
    Particles& particles() { return *particles_; }
    Platform& platform() { return platform_; }
    Renderer& renderer() { return renderer_; }
    InputState& input() { return input_; }
    const std::string& workingDirectory() const { return gameDir_; }
    std::vector<FileHandle>& files() { return files_; }

    // Script-visible state
    double score_ = 0, lives_ = -1, health_ = 100;
    int transitionKind_ = 0, transitionSteps_ = 80;
    bool errorOccurred_ = false;
    std::string errorLast_;
    int cursorSprite_ = -1;
    int viewCurrent_ = 0;
    double fps_ = 30;
    std::atomic<bool> directKeys_[256];  // keyboard_check_direct state (host thread writes)

    // File handles used by file_text_* and file_bin_* (GM8 allows up to 32).
    std::vector<FileHandle> files_;

private:
    friend struct Builtins;
    void buildTables();
    void buildObjectEvents();
    void rebuildEventIndex();
    void loadRoom(int index);
    void frame();
    void runStepEvents(int sub);
    void runAlarms();
    void runKeyboardEvents();
    void runMouseEvents();
    void runCollisions();
    void runBoundaryEvents();
    void applyMotion();
    void advanceAnimation();
    void cleanupDestroyed();
    void runOtherEventAll(int sub);
    void runDrawEvents();
    void updateViews();
    void throttleFrame();
    void handlePending();
    void handleRunnerKeys();
    EventChain resolveEvent(int object, int type, int sub);
    void executeActions(std::vector<CompiledAction>& actions, int ownerObject, Instance* self, Instance* other,
                        int type, int sub);
    void computeWindowSize();
    void mapMouseToRoom(double wx, double wy, double& rx, double& ry);

    std::unique_ptr<GameData> data_;
    Platform& platform_;
    std::string gameDir_;
    GameFiles gameFiles_;
    Framebuffer fb_;
    Renderer renderer_;
    std::unique_ptr<Particles> particles_;

    // symbols & tables
    std::unordered_map<std::string, int> symbols_;
    std::vector<std::string> symbolNames_;
    std::vector<bool> globalvarFlags_;
    std::unordered_map<std::string, int> builtinVars_;
    std::unordered_map<std::string, Value> constants_;
    std::unordered_map<std::string, std::string> userConstantSource_;
    std::unordered_map<std::string, const BuiltinFunction*> functions_;
    std::unordered_map<std::string, int> scriptNames_;
    std::vector<std::unique_ptr<Code>> scriptCode_;
    std::unordered_map<std::string, std::unique_ptr<Code>> codeCache_;
    std::unordered_set<std::string> warned_;

    // objects
    std::vector<std::deque<std::vector<CompiledAction>>> objectEventActions_;  // [object][handler]
    std::vector<std::unordered_map<int, int>> ownHandlers_;                   // [object][(type<<16)|sub] → handler
    std::vector<std::unordered_map<int, int>> objectEventIndex_;              // resolved with inheritance
    std::deque<Action> dynamicActions_;
    std::vector<std::vector<int>> descendants_;                                 // [object] → self + children
    std::vector<std::vector<int>> objectsWithEventType_;                        // [type] → objects (incl. inherited)

    // instances
    std::vector<std::unique_ptr<Instance>> owned_;
    std::vector<Instance*> live_;  // creation order
    std::unordered_map<int, Instance*> byId_;
    std::vector<std::vector<Instance*>> byObject_;
    int nextInstanceId_ = 100001;
    uint64_t nextOrder_ = 1;

    // globals
    VarMap globals_;
    Instance dummy_;

    // fonts
    std::unique_ptr<Font> defaultFont_;
    bool defaultFontTried_ = false;
    std::unique_ptr<Font> dialogFont_;
    bool dialogFontTried_ = false;

    // sound
    int currentMusic_ = -1;
    std::vector<bool> soundUploaded_;

    // rooms
    RoomState room_;
    std::vector<RoomState> storedRooms_;
    int pendingRoom_ = -1;
    std::string pendingLoad_;
    bool pendingRestart_ = false;
    bool pendingEnd_ = false;
    bool aborted_ = false;
    void runGameEnd();
    bool mustStopNow() const;
    bool gameStarted_ = false;
    int windowW_ = 640, windowH_ = 480;
    int nextTileId_ = 10000001;

    // input
    InputState input_;
    std::mutex inputMutex_;
    std::vector<HostInputEvent> inputQueue_;

    // run control
    std::atomic<bool> stop_{false};
    std::atomic<bool> ending_{false};
    std::atomic<double> stopDeadline_{0};
    std::atomic<bool> paused_{false};
    bool presented_ = false;
    std::atomic<double> speedFactor_{1.0};
    std::atomic<int> stepRate_{30};
    bool headless_ = false;
    bool waitingForKey_ = false;
    bool polling_ = false;
    bool polledThisStep_ = false;  // io_handle() ran during this step
    int framesThisStep_ = 0;       // frames drawn by screen_redraw()/screen_refresh() this step
    void beginStepInput();
    void applyHostEvent(const HostInputEvent& e);
    uint64_t maxFrames_ = 0;
    uint64_t frameCount_ = 0;
    double clockMs_ = 0;  // headless clock
    double nextFrameAt_ = 0;
    double startTime_ = 0;
    int stopCheckCounter_ = 0;
    uint32_t randSeed_ = 0;
};

// Builtin variable ids (GMBuiltinVars.cpp).
void registerBuiltinVars(std::unordered_map<std::string, int>& out);
// Builtin function tables (GMFunctions*.cpp).
const std::vector<BuiltinFunction>& builtinFunctions();
void registerConstants(std::unordered_map<std::string, Value>& out);

} // namespace gm8
