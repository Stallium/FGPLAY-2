// FGplay GameMaker 8 runtime — game loop, rooms, instances and events.
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <thread>

#include <sys/stat.h>

#include "GMBuiltinVars.h"
#include "GMRuntime.h"

namespace gm8 {

namespace {

constexpr double kDeg = 3.14159265358979323846 / 180.0;

double monotonicMs() {
    using namespace std::chrono;
    return duration<double, std::milli>(steady_clock::now().time_since_epoch()).count();
}

inline int key(int type, int sub) { return (type << 16) | (sub & 0xFFFF); }

} // namespace

Game::Game(std::unique_ptr<GameData> data, Platform& platform, std::string gameDirectory, std::string saveDirectory)
    : data_(std::move(data)), platform_(platform), gameDir_(std::move(gameDirectory)),
      gameFiles_(gameDir_, std::move(saveDirectory)), renderer_(fb_) {
    if (!gameDir_.empty() && gameDir_.back() == '/') gameDir_.pop_back();
    for (auto& k : directKeys_) k.store(false);
    randSeed_ = static_cast<uint32_t>(std::chrono::system_clock::now().time_since_epoch().count());
    files_.resize(33);
    particles_ = std::make_unique<Particles>(*this);
    buildTables();
    buildObjectEvents();
    nextInstanceId_ = data_->lastInstanceId + 1;
    nextTileId_ = data_->lastTileId + 1;
    dummy_.id = 0;
    dummy_.objectIndex = 0;
}

Game::~Game() = default;

// ---------------------------------------------------------------- tables

int Game::symbol(const std::string& name) {
    auto it = symbols_.find(name);
    if (it != symbols_.end()) return it->second;
    int id = static_cast<int>(symbolNames_.size());
    symbols_[name] = id;
    symbolNames_.push_back(name);
    return id;
}

int Game::builtinVar(const std::string& name) {
    auto it = builtinVars_.find(name);
    return it == builtinVars_.end() ? -1 : it->second;
}

bool Game::constant(const std::string& name, Value& out) {
    auto it = constants_.find(name);
    if (it != constants_.end()) {
        out = it->second;
        return true;
    }
    auto us = userConstantSource_.find(name);
    if (us != userConstantSource_.end()) {
        // Evaluate the user constant expression once, on first use.
        std::string src = "return " + us->second + ";";
        userConstantSource_.erase(us);
        constants_[name] = Value(0.0);
        auto code = compileGML(src, "constant " + name, *this);
        Value v = runCode(code.get(), &dummy_, &dummy_, -1, 0, -1);
        constants_[name] = v;
        out = v;
        return true;
    }
    return false;
}

const BuiltinFunction* Game::function(const std::string& name) {
    auto it = functions_.find(name);
    return it == functions_.end() ? nullptr : it->second;
}

int Game::script(const std::string& name) {
    auto it = scriptNames_.find(name);
    return it == scriptNames_.end() ? -1 : it->second;
}

void Game::buildTables() {
    registerBuiltinVars(builtinVars_);
    registerConstants(constants_);
    for (auto& f : builtinFunctions()) functions_[f.name] = &f;
    auto addNames = [&](auto& list) {
        for (size_t i = 0; i < list.size(); ++i)
            if (list[i].exists && !list[i].name.empty()) constants_[list[i].name] = Value(static_cast<double>(i));
    };
    addNames(data_->sprites);
    addNames(data_->sounds);
    addNames(data_->backgrounds);
    addNames(data_->paths);
    addNames(data_->fonts);
    addNames(data_->timelines);
    addNames(data_->objects);
    addNames(data_->rooms);
    for (size_t i = 0; i < data_->scripts.size(); ++i) {
        if (!data_->scripts[i].exists) continue;
        scriptNames_[data_->scripts[i].name] = static_cast<int>(i);
        constants_[data_->scripts[i].name] = Value(static_cast<double>(i));
    }
    for (auto& c : data_->constants) userConstantSource_[c.name] = c.expression;
    scriptCode_.resize(data_->scripts.size());
}

void Game::buildObjectEvents() {
    size_t n = data_->objects.size();
    objectEventActions_.clear();
    objectEventActions_.resize(n);
    ownHandlers_.assign(n, {});
    byObject_.assign(n, {});
    for (size_t o = 0; o < n; ++o) {
        auto& obj = data_->objects[o];
        for (size_t h = 0; h < obj.events.size(); ++h) {
            auto& handler = obj.events[h];
            objectEventActions_[o].emplace_back();
            auto& compiled = objectEventActions_[o].back();
            compiled.resize(handler.actions.size());
            for (size_t a = 0; a < handler.actions.size(); ++a) compiled[a].action = &handler.actions[a];
            ownHandlers_[o][key(handler.type, handler.sub)] = static_cast<int>((o << 12) | h);
        }
    }
    rebuildEventIndex();
}

void Game::rebuildEventIndex() {
    size_t n = data_->objects.size();
    objectEventIndex_.assign(n, {});
    descendants_.assign(n, {});
    // Resolve inheritance: an object uses its parent's handler unless it defines its own.
    std::vector<int> state(n, 0);
    std::function<void(size_t)> resolve = [&](size_t o) {
        if (state[o] != 0) return;  // done, or cycle guard
        state[o] = 1;
        int parent = data_->objects[o].parentIndex;
        if (parent >= 0 && parent < static_cast<int>(n) && static_cast<size_t>(parent) != o) {
            resolve(static_cast<size_t>(parent));
            objectEventIndex_[o] = objectEventIndex_[parent];
        }
        for (auto& kv : ownHandlers_[o]) objectEventIndex_[o][kv.first] = kv.second;
        state[o] = 2;
    };
    for (size_t o = 0; o < n; ++o) resolve(o);
    for (size_t o = 0; o < n; ++o) {
        if (!data_->objects[o].exists) continue;
        int cur = static_cast<int>(o);
        int guard = 0;
        while (cur >= 0 && cur < static_cast<int>(n) && guard++ < 64) {
            descendants_[cur].push_back(static_cast<int>(o));
            cur = data_->objects[cur].parentIndex;
        }
    }
    objectsWithEventType_.assign(EvTypeCount, {});
    for (size_t o = 0; o < n; ++o) {
        bool has[EvTypeCount] = {};
        for (auto& kv : objectEventIndex_[o]) {
            int t = kv.first >> 16;
            if (t >= 0 && t < EvTypeCount) has[t] = true;
        }
        for (int t = 0; t < EvTypeCount; ++t)
            if (has[t]) objectsWithEventType_[t].push_back(static_cast<int>(o));
    }
}

void Game::addObjectEvent(int object, int type, int sub, const std::string& code) {
    if (object < 0 || object >= static_cast<int>(data_->objects.size())) return;
    Action a;
    a.libId = 1;
    a.actionId = 603;
    a.kind = 7;
    a.appliesTo = kSelf;
    a.paramCount = 1;
    a.params[0] = code;
    dynamicActions_.push_back(a);
    int k = key(type, sub);
    auto it = ownHandlers_[object].find(k);
    if (it != ownHandlers_[object].end() && (it->second >> 12) == object) {
        CompiledAction ca;
        ca.action = &dynamicActions_.back();
        objectEventActions_[object][it->second & 0xFFF].push_back(std::move(ca));
    } else {
        objectEventActions_[object].emplace_back();
        CompiledAction ca;
        ca.action = &dynamicActions_.back();
        objectEventActions_[object].back().push_back(std::move(ca));
        ownHandlers_[object][k] = static_cast<int>((object << 12) | (objectEventActions_[object].size() - 1));
    }
    rebuildEventIndex();
}

void Game::clearObjectEvent(int object, int type, int sub) {
    if (object < 0 || object >= static_cast<int>(data_->objects.size())) return;
    ownHandlers_[object].erase(key(type, sub));
    rebuildEventIndex();
}

void Game::setObjectParent(int object, int parent) {
    if (object < 0 || object >= static_cast<int>(data_->objects.size())) return;
    data_->objects[object].parentIndex = parent;
    rebuildEventIndex();
}

bool Game::objectIsA(int object, int ancestor) const {
    int guard = 0;
    while (object >= 0 && object < static_cast<int>(data_->objects.size()) && guard++ < 64) {
        if (object == ancestor) return true;
        object = data_->objects[object].parentIndex;
    }
    return false;
}

// ---------------------------------------------------------------- utilities

void Game::warnOnce(const std::string& k, const std::string& message) {
    if (warned_.insert(k).second) platform_.log("[GM8] " + message);
}

void Game::error(const std::string& message) {
    errorOccurred_ = true;
    errorLast_ = message;
    warnOnce("err:" + message, "error: " + message);
}

double Game::nowMs() const { return headless_ ? clockMs_ : monotonicMs() - startTime_; }

// A step gets this long to finish when the player leaves, so that Game End finds the game
// between steps, as on Windows; and Game End, which may be saving, gets this long too.
constexpr double kStepGraceMs = 400, kGameEndGraceMs = 3000;

bool Game::mustStopNow() const { return stop_.load() && monotonicMs() > stopDeadline_.load(); }

void Game::checkStop() {
    if ((++stopCheckCounter_ & 1023) == 0 && mustStopNow()) throw GameQuit{};
}

void Game::requestStop() {
    if (stop_.load()) return;
    stopDeadline_.store(monotonicMs() + (ending_.load() ? kGameEndGraceMs : kStepGraceMs));
    stop_.store(true);
}

// Game End, once: the game closed by itself or the player left it, always between steps. A
// step cut halfway, or one that failed, skips it: the event could save half a change.
void Game::runGameEnd() {
    ending_.store(true);
    if (stop_.load()) stopDeadline_.store(monotonicMs() + kGameEndGraceMs);
    runOtherEventAll(3);
}

void Game::setPaused(bool p) {
    if (paused_.exchange(p) || !p) return;
    // Whoever paused now owns the keyboard, and may keep the release of a held key.
    for (int k = 1; k < 256; ++k) {
        if (!directKeys_[k].load()) continue;
        HostInputEvent up;
        up.kind = HostInputEvent::KeyUp;
        up.code = k;
        pushInput(up);
    }
}

void Game::pushInput(const HostInputEvent& e) {
    // Typed into the menu that paused the game, not into the game.
    if (paused_.load() && (e.kind == HostInputEvent::KeyDown || e.kind == HostInputEvent::Char)) return;
    if (e.kind == HostInputEvent::KeyDown && e.code >= 0 && e.code < 256) directKeys_[e.code].store(true);
    if (e.kind == HostInputEvent::KeyUp && e.code >= 0 && e.code < 256) directKeys_[e.code].store(false);
    std::lock_guard<std::mutex> lock(inputMutex_);
    inputQueue_.push_back(e);
}

void Game::ioHandle() {
    polledThisStep_ = true;
    showFirstPicture();
    if (headless_) {
        clockMs_ += 1;
        polling_ = true;
        if (onIdle) onIdle(*this);
        polling_ = false;
        if (stop_.load()) throw GameQuit{};
        processHostInput();
        return;
    }
    if (processHostInput() == 0) {
        if (stop_.load()) throw GameQuit{};
        while (paused_.load() && !stop_.load()) std::this_thread::sleep_for(std::chrono::milliseconds(20));
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
}

void Game::beginStepInput() {
    polledThisStep_ = false;
    framesThisStep_ = 0;
}

void Game::pumpInputFromLoop(bool presented) {
    if (presented) ++framesThisStep_;
    // Only inside a GML loop: one that polled with io_handle() this step, or that drew more
    // than one frame by hand. Ordinary step code keeps reading input once per step.
    if (!polledThisStep_ && framesThisStep_ < 2) return;
    if (headless_) {
        // Headless time only moves while the game waits; a loop that just redraws must let
        // it move too, or the script driver could never deliver the next input.
        clockMs_ += 1;
        if (onIdle) onIdle(*this);
        if (stop_.load()) throw GameQuit{};
    }
    // Releases only: presses and typed characters still wait for the loop's own io_handle(),
    // in order. A release whose press is still queued stays behind that press.
    std::vector<HostInputEvent> releases;
    {
        std::lock_guard<std::mutex> lock(inputMutex_);
        bool keyQueued[256] = {}, buttonQueued[4] = {};
        std::vector<HostInputEvent> kept;
        for (const auto& e : inputQueue_) {
            bool key = e.code > 0 && e.code < 256, button = e.code >= 1 && e.code <= 3;
            if (e.kind == HostInputEvent::KeyDown && key) keyQueued[e.code] = true;
            if (e.kind == HostInputEvent::MouseDown && button) buttonQueued[e.code] = true;
            bool release = (e.kind == HostInputEvent::KeyUp && key && !keyQueued[e.code]) ||
                           (e.kind == HostInputEvent::MouseUp && button && !buttonQueued[e.code]);
            (release ? releases : kept).push_back(e);
        }
        inputQueue_.swap(kept);
    }
    for (const auto& e : releases) applyHostEvent(e);
}

void Game::applyHostEvent(const HostInputEvent& e) {
    switch (e.kind) {
    case HostInputEvent::KeyDown:
        if (e.code > 0 && e.code < 256) {
            if (!input_.down[e.code]) input_.pressed[e.code] = true;
            input_.down[e.code] = true;
            input_.lastKey = e.code;
            input_.currentKey = e.code;
        }
        break;
    case HostInputEvent::KeyUp:
        if (e.code > 0 && e.code < 256) {
            if (input_.down[e.code]) input_.released[e.code] = true;
            input_.down[e.code] = false;
            if (input_.currentKey == e.code) input_.currentKey = 0;
        }
        break;
    case HostInputEvent::MouseDown:
        if (e.code >= 1 && e.code <= 3) {
            if (!input_.mouseDown[e.code]) input_.mousePressed[e.code] = true;
            input_.mouseDown[e.code] = true;
            input_.mouseLastButton = e.code;
        }
        input_.mouseX = e.x;
        input_.mouseY = e.y;
        break;
    case HostInputEvent::MouseUp:
        if (e.code >= 1 && e.code <= 3) {
            if (input_.mouseDown[e.code]) input_.mouseReleased[e.code] = true;
            input_.mouseDown[e.code] = false;
        }
        input_.mouseX = e.x;
        input_.mouseY = e.y;
        break;
    case HostInputEvent::MouseMove:
        input_.mouseX = e.x;
        input_.mouseY = e.y;
        break;
    case HostInputEvent::Char:
        input_.lastChar = e.code;
        if (e.code == 8) {
            if (!input_.keyboardString.empty()) input_.keyboardString.pop_back();
        } else if (e.code >= 32 && e.code < 256) {
            input_.keyboardString.push_back(static_cast<char>(e.code));
            if (input_.keyboardString.size() > 1024) input_.keyboardString.erase(0, 1);
        }
        break;
    }
}

int Game::processHostInput() {
    std::vector<HostInputEvent> events;
    {
        std::lock_guard<std::mutex> lock(inputMutex_);
        events.swap(inputQueue_);
    }
    // A touch tap can press and release a key between two polls. The release then waits
    // for the next poll, so keyboard_check() sees the key down at least once.
    std::vector<HostInputEvent> deferred;
    bool pressedNow[256] = {}, clickedNow[4] = {};
    for (auto& e : events) {
        if (!deferred.empty()) {
            deferred.push_back(e);
            continue;
        }
        if (e.kind == HostInputEvent::KeyUp && e.code > 0 && e.code < 256 && pressedNow[e.code]) {
            deferred.push_back(e);
            continue;
        }
        if (e.kind == HostInputEvent::MouseUp && e.code >= 1 && e.code <= 3 && clickedNow[e.code]) {
            deferred.push_back(e);
            continue;
        }
        if (e.kind == HostInputEvent::KeyDown && e.code > 0 && e.code < 256) pressedNow[e.code] = true;
        if (e.kind == HostInputEvent::MouseDown && e.code >= 1 && e.code <= 3) clickedNow[e.code] = true;
        applyHostEvent(e);
    }
    if (!deferred.empty()) {
        std::lock_guard<std::mutex> lock(inputMutex_);
        inputQueue_.insert(inputQueue_.begin(), deferred.begin(), deferred.end());
    }
    return static_cast<int>(events.size() - deferred.size());
}

void Game::sleepMs(double ms) {
    if (ms <= 0) return;
    showFirstPicture();
    if (headless_) {
        clockMs_ += ms;
        if (onIdle) onIdle(*this);
        if (mustStopNow()) throw GameQuit{};
        return;
    }
    double end = monotonicMs() + ms / speedFactor_.load();
    while (true) {
        if (mustStopNow()) throw GameQuit{};
        if (stop_.load()) return;  // leaving: the step finishes without the wait
        if (paused_.load()) {
            double pausedAt = monotonicMs();
            while (paused_.load() && !stop_.load()) std::this_thread::sleep_for(std::chrono::milliseconds(20));
            end += monotonicMs() - pausedAt;
            continue;
        }
        double left = end - monotonicMs();
        if (left <= 0) break;
        std::this_thread::sleep_for(std::chrono::microseconds(static_cast<int64_t>(std::min(left, 20.0) * 1000)));
    }
}

// keyboard_wait / mouse_wait: wait for a new press; keys already pressed this step do not count.
void Game::waitForKey(bool mouse) {
    for (int k = 0; k < 256; ++k) input_.pressed[k] = false;
    for (int k = 0; k < 4; ++k) input_.mousePressed[k] = false;
    struct Flag {
        bool& f;
        bool was;
        explicit Flag(bool& flag) : f(flag), was(flag) { f = true; }
        ~Flag() { f = was; }
    } waiting(waitingForKey_);
    for (int guard = 0; !stop_.load(); ++guard) {
        processHostInput();
        if (mouse) {
            for (int b = 1; b <= 3; ++b)
                if (input_.mousePressed[b]) return;
        } else {
            for (int k = 1; k < 256; ++k)
                if (input_.pressed[k]) return;
        }
        if (headless_ && guard > 600) return;  // headless runs never block forever on input
        sleepMs(16);
    }
    throw GameQuit{};
}

std::string Game::roomName(int index) const {
    if (index < 0 || index >= static_cast<int>(data_->rooms.size())) return {};
    return data_->rooms[index].name;
}

bool Game::writeFile(const std::string& gmPath, const std::string& data) {
    if (gameFiles_.write(gmPath, data)) return true;
    reportWriteFailure(gmPath);
    return false;
}

void Game::reportWriteFailure(const std::string& gmPath) {
    int code = gameFiles_.lastError();
    warnOnce("write:" + gmPath, "no se pudo escribir " + gmPath + " (" + std::strerror(code) + ")");
    if (onWriteFailure) onWriteFailure(gmPath, code);
}

// ---------------------------------------------------------------- instances

static inline bool alive(const Instance* i) { return !i->destroyed && i->active; }

Instance* Game::findInstance(int id) {
    auto it = byId_.find(id);
    if (it == byId_.end() || !alive(it->second)) return nullptr;
    return it->second;
}

void Game::instancesOf(int object, std::vector<Instance*>& out) {
    if (object < 0 || object >= static_cast<int>(descendants_.size())) return;
    auto& ds = descendants_[object];
    if (ds.size() == 1) {
        for (Instance* i : byObject_[ds[0]])
            if (alive(i)) out.push_back(i);
        return;
    }
    size_t start = out.size();
    for (int d : ds)
        for (Instance* i : byObject_[d])
            if (alive(i)) out.push_back(i);
    std::sort(out.begin() + static_cast<long>(start), out.end(),
              [](Instance* a, Instance* b) { return a->order < b->order; });
}

int Game::instanceCount(int object) {
    if (object < 0 || object >= static_cast<int>(descendants_.size())) return 0;
    int n = 0;
    for (int d : descendants_[object])
        for (Instance* i : byObject_[d])
            if (alive(i)) ++n;
    return n;
}

void Game::targets(double whoD, Ctx& c, std::vector<Instance*>& out) {
    int who = gmRoundInt(whoD);
    switch (who) {
    case kSelf:
        if (c.self) out.push_back(c.self);
        return;
    case kOther:
        if (c.other) out.push_back(c.other);
        return;
    case kAll:
        for (Instance* i : live_)
            if (alive(i)) out.push_back(i);
        return;
    default:
        break;
    }
    if (who < 0) return;
    if (who < 100000) {
        instancesOf(who, out);
        return;
    }
    if (Instance* i = findInstance(who)) out.push_back(i);
}

Instance* Game::firstTarget(double whoD, Ctx& c) {
    int who = gmRoundInt(whoD);
    if (who == kSelf) return c.self;
    if (who == kOther) return c.other;
    if (who == kAll) {
        for (Instance* i : live_)
            if (alive(i)) return i;
        return nullptr;
    }
    if (who < 0) return nullptr;
    if (who < 100000) {
        if (who >= static_cast<int>(descendants_.size())) return nullptr;
        Instance* best = nullptr;
        for (int d : descendants_[who])
            for (Instance* i : byObject_[d])
                if (alive(i) && (!best || i->order < best->order)) {
                    best = i;
                    break;
                }
        return best;
    }
    return findInstance(who);
}

Instance* Game::createInstance(double x, double y, int object, int forcedId, bool runCreate) {
    if (object < 0 || object >= static_cast<int>(data_->objects.size()) || !data_->objects[object].exists) {
        error("instance_create con objeto inexistente " + std::to_string(object));
        return nullptr;
    }
    auto inst = std::make_unique<Instance>();
    Instance* i = inst.get();
    const Object& o = data_->objects[object];
    i->id = forcedId >= 0 ? forcedId : nextInstanceId_++;
    i->objectIndex = object;
    i->order = nextOrder_++;
    i->x = i->xstart = i->xprevious = x;
    i->y = i->ystart = i->yprevious = y;
    i->spriteIndex = o.spriteIndex;
    i->maskIndex = o.maskIndex;
    i->visible = o.visible;
    i->solid = o.solid;
    i->persistent = o.persistent;
    i->depth = o.depth;
    owned_.push_back(std::move(inst));
    live_.push_back(i);
    byId_[i->id] = i;
    byObject_[object].push_back(i);
    if (runCreate) runEvent(i, i, EvCreate, 0);
    return i;
}

void Game::changeInstanceObject(Instance* i, int object) {
    if (i->objectIndex >= 0 && i->objectIndex < static_cast<int>(byObject_.size())) {
        auto& list = byObject_[i->objectIndex];
        list.erase(std::remove(list.begin(), list.end(), i), list.end());
    }
    const Object& o = data_->objects[object];
    i->objectIndex = object;
    i->spriteIndex = o.spriteIndex;
    i->maskIndex = o.maskIndex;
    i->depth = o.depth;
    i->solid = o.solid;
    i->visible = o.visible;
    i->persistent = o.persistent;
    Sprite* s = sprite(o.spriteIndex);
    if (!s || std::floor(i->imageIndex) >= static_cast<double>(s->frames.size())) i->imageIndex = 0;
    auto& list = byObject_[object];
    list.insert(std::upper_bound(list.begin(), list.end(), i, [](Instance* x, Instance* y) { return x->order < y->order; }), i);
}

void Game::destroyInstance(Instance* inst, bool runEvent_) {
    if (!inst || inst->destroyed || inst == &dummy_) return;
    if (runEvent_) runEvent(inst, inst, EvDestroy, 0);
    inst->destroyed = true;
}

void Game::cleanupDestroyed() {
    bool any = false;
    for (Instance* i : live_)
        if (i->destroyed) {
            any = true;
            break;
        }
    if (!any) return;
    live_.erase(std::remove_if(live_.begin(), live_.end(), [](Instance* i) { return i->destroyed; }), live_.end());
    for (auto& list : byObject_)
        list.erase(std::remove_if(list.begin(), list.end(), [](Instance* i) { return i->destroyed; }), list.end());
    for (auto it = byId_.begin(); it != byId_.end();) {
        if (it->second->destroyed) it = byId_.erase(it);
        else ++it;
    }
    owned_.erase(std::remove_if(owned_.begin(), owned_.end(), [](const std::unique_ptr<Instance>& i) { return i->destroyed; }),
                 owned_.end());
}

// ---------------------------------------------------------------- events

EventChain Game::resolveEvent(int object, int type, int sub) {
    EventChain ch;
    if (object < 0 || object >= static_cast<int>(objectEventIndex_.size())) return ch;
    auto& idx = objectEventIndex_[object];
    auto it = idx.find(key(type, sub));
    if (it == idx.end()) return ch;
    int owner = it->second >> 12, handler = it->second & 0xFFF;
    ch.object = owner;
    ch.actions = &objectEventActions_[owner][handler];
    return ch;
}

bool Game::hasEvent(int object, int type, int sub) {
    if (object < 0 || object >= static_cast<int>(objectEventIndex_.size())) return false;
    return objectEventIndex_[object].count(key(type, sub)) != 0;
}

void Game::runEvent(Instance* inst, Instance* other, int type, int sub) {
    if (!inst) return;
    EventChain ch = resolveEvent(inst->objectIndex, type, sub);
    if (!ch.actions) return;
    executeActions(*ch.actions, ch.object, inst, other ? other : inst, type, sub);
}

void Game::executeActions(std::vector<CompiledAction>& actions, int ownerObject, Instance* self, Instance* other,
                          int type, int sub) {
    for (auto& ca : actions) {
        const Action& a = *ca.action;
        if (a.libId == 1 && a.actionId == 603) {
            if (!ca.compiled) {
                ca.compiled = true;
                std::string name = data_->objects[ownerObject].name + " ev" + std::to_string(type) + ":" + std::to_string(sub);
                ca.code = compileGML(a.params[0], name, *this);
                if (!ca.code->ok) error("error de compilación en " + name + ": " + ca.code->error);
            }
            if (a.appliesTo == kSelf) {
                runCode(ca.code.get(), self, other, type, sub, ownerObject);
            } else if (a.appliesTo == kOther) {
                runCode(ca.code.get(), other, self, type, sub, ownerObject);
            } else {
                Ctx tmp;
                tmp.self = self;
                tmp.other = other;
                std::vector<Instance*> ts;
                targets(a.appliesTo, tmp, ts);
                for (Instance* t : ts) runCode(ca.code.get(), t, self, type, sub, ownerObject);
            }
        } else if (a.libId == 1 && a.actionId == 604) {
            Ctx c;
            c.self = self;
            c.other = other;
            c.eventType = type;
            c.eventSub = sub;
            c.eventObject = ownerObject;
            runInherited(c);
        } else if (a.libId == 1 && a.actionId == 601) {
            int scriptIndex = std::atoi(a.params[0].c_str());
            Value args[5];
            int argc = 0;
            for (int k = 1; k < a.paramCount && k <= 5; ++k) {
                Code* code = compileCached("return " + a.params[k] + ";", "argumento de acción");
                args[argc++] = runCode(code, self, other, type, sub, ownerObject);
            }
            Ctx c;
            c.self = self;
            c.other = other;
            c.eventType = type;
            c.eventSub = sub;
            c.eventObject = ownerObject;
            try {
                callScript(scriptIndex, c, args, argc);
            } catch (const GMLError& e) {
                error(e.what());
            }
        } else {
            warnOnce("dnd:" + std::to_string(a.libId) + ":" + std::to_string(a.actionId),
                     "acción D&D no compatible: lib " + std::to_string(a.libId) + " id " + std::to_string(a.actionId));
        }
    }
}

void Game::runInherited(Ctx& c) {
    if (c.eventObject < 0 || c.eventObject >= static_cast<int>(data_->objects.size())) return;
    int parent = data_->objects[c.eventObject].parentIndex;
    if (parent < 0) return;
    EventChain ch = resolveEvent(parent, c.eventType, c.eventSub);
    if (!ch.actions) return;
    executeActions(*ch.actions, ch.object, c.self, c.other, c.eventType, c.eventSub);
}

void Game::performEvent(Ctx& c, Instance* target, int type, int sub, bool asObject, int object) {
    if (!target) return;
    if (asObject) {
        EventChain ch = resolveEvent(object, type, sub);
        if (ch.actions) executeActions(*ch.actions, ch.object, target, c.other, type, sub);
        return;
    }
    runEvent(target, c.other, type, sub);
}

void Game::runStepEvents(int sub) {
    std::vector<Instance*> snapshot = live_;
    for (Instance* i : snapshot) {
        if (i->destroyed || !i->active) continue;
        if (hasEvent(i->objectIndex, EvStep, sub)) runEvent(i, i, EvStep, sub);
        if (pendingRoom_ >= 0 || pendingRestart_ || pendingEnd_) return;
    }
}

void Game::runAlarms() {
    std::vector<Instance*> snapshot = live_;
    for (Instance* i : snapshot) {
        if (i->destroyed || !i->active) continue;
        for (int a = 0; a < 12; ++a) {
            if (i->alarm[a] <= 0) continue;
            i->alarm[a] -= 1;
            if (i->alarm[a] <= 0) {
                i->alarm[a] = -1;
                if (hasEvent(i->objectIndex, EvAlarm, a)) runEvent(i, i, EvAlarm, a);
                if (i->destroyed) break;
            }
        }
        if (pendingRoom_ >= 0 || pendingRestart_ || pendingEnd_) return;
    }
}

void Game::runKeyboardEvents() {
    bool anyDown = false, anyPressed = false, anyReleased = false;
    for (int k = 1; k < 256; ++k) {
        anyDown |= input_.down[k];
        anyPressed |= input_.pressed[k];
        anyReleased |= input_.released[k];
    }
    auto fire = [&](int type, auto pred) {
        if (objectsWithEventType_[type].empty()) return;
        for (int k = 0; k < 256; ++k) {
            bool active = k == 0 ? !pred(-1) : (k == 1 ? pred(-2) : pred(k));
            if (!active) continue;
            std::vector<Instance*> snapshot = live_;
            for (Instance* i : snapshot) {
                if (i->destroyed || !i->active) continue;
                if (hasEvent(i->objectIndex, type, k)) runEvent(i, i, type, k);
            }
        }
    };
    fire(EvKeyboard, [&](int k) { return k == -1 ? anyDown : k == -2 ? anyDown : input_.down[k]; });
    if (pendingRoom_ >= 0 || pendingRestart_ || pendingEnd_) return;
    // GameMaker 8 runs mouse events between the keyboard and the key press events.
    runMouseEvents();
    if (pendingRoom_ >= 0 || pendingRestart_ || pendingEnd_) return;
    fire(EvKeyPress, [&](int k) { return k == -1 ? anyPressed : k == -2 ? anyPressed : input_.pressed[k]; });
    if (pendingRoom_ >= 0 || pendingRestart_ || pendingEnd_) return;
    fire(EvKeyRelease, [&](int k) { return k == -1 ? anyReleased : k == -2 ? anyReleased : input_.released[k]; });
}

void Game::mapMouseToRoom(double wx, double wy, double& rx, double& ry) {
    rx = wx;
    ry = wy;
    if (room_.viewsEnabled) {
        for (int v = 0; v < 8; ++v) {
            ViewState& vs = room_.views[v];
            if (!vs.visible) continue;
            if (wx >= vs.xport && wx < vs.xport + vs.wport && wy >= vs.yport && wy < vs.yport + vs.hport) {
                rx = vs.xview + (wx - vs.xport) * (vs.wport != 0 ? vs.wview / vs.wport : 1);
                ry = vs.yview + (wy - vs.yport) * (vs.hport != 0 ? vs.hview / vs.hport : 1);
                return;
            }
        }
        for (int v = 0; v < 8; ++v)
            if (room_.views[v].visible) {
                ViewState& vs = room_.views[v];
                rx = vs.xview + (wx - vs.xport) * (vs.wport != 0 ? vs.wview / vs.wport : 1);
                ry = vs.yview + (wy - vs.yport) * (vs.hport != 0 ? vs.hview / vs.hport : 1);
                return;
            }
    }
}

void Game::runMouseEvents() {
    if (objectsWithEventType_[EvMouse].empty()) return;
    double mx, my;
    mapMouseToRoom(input_.mouseX, input_.mouseY, mx, my);
    std::vector<Instance*> snapshot = live_;
    auto& hovered = hoveredInstances;
    for (Instance* i : snapshot) {
        if (i->destroyed || !i->active) continue;
        auto& idx = objectEventIndex_[i->objectIndex];
        bool anyMouse = false;
        for (auto& kv : idx)
            if ((kv.first >> 16) == EvMouse) {
                anyMouse = true;
                break;
            }
        if (!anyMouse) continue;
        bool over = pointInInstance(i, mx, my);
        auto fireIf = [&](int sub, bool cond) {
            if (cond && hasEvent(i->objectIndex, EvMouse, sub) && !i->destroyed) runEvent(i, i, EvMouse, sub);
        };
        bool anyBtn = input_.mouseDown[1] || input_.mouseDown[2] || input_.mouseDown[3];
        fireIf(0, over && input_.mouseDown[1]);
        fireIf(1, over && input_.mouseDown[2]);
        fireIf(2, over && input_.mouseDown[3]);
        fireIf(3, over && !anyBtn);
        fireIf(4, over && input_.mousePressed[1]);
        fireIf(5, over && input_.mousePressed[2]);
        fireIf(6, over && input_.mousePressed[3]);
        fireIf(7, over && input_.mouseReleased[1]);
        fireIf(8, over && input_.mouseReleased[2]);
        fireIf(9, over && input_.mouseReleased[3]);
        bool was = hovered.count(i->id) != 0;
        fireIf(10, over && !was);
        fireIf(11, !over && was);
        if (over) hovered.insert(i->id);
        else hovered.erase(i->id);
        fireIf(50, input_.mouseDown[1]);
        fireIf(51, input_.mouseDown[2]);
        fireIf(52, input_.mouseDown[3]);
        fireIf(53, input_.mousePressed[1]);
        fireIf(54, input_.mousePressed[2]);
        fireIf(55, input_.mousePressed[3]);
        fireIf(56, input_.mouseReleased[1]);
        fireIf(57, input_.mouseReleased[2]);
        fireIf(58, input_.mouseReleased[3]);
        if (pendingRoom_ >= 0 || pendingRestart_ || pendingEnd_) return;
    }
}

void Game::applyMotion() {
    std::vector<Instance*> snapshot = live_;
    for (Instance* i : snapshot) {
        if (i->destroyed || !i->active) continue;
        if (i->friction != 0 && i->speed != 0) {
            double s = i->speed;
            double ns = s > 0 ? std::max(0.0, s - i->friction) : std::min(0.0, s + i->friction);
            i->setSpeedDirection(ns, i->direction);
        }
        if (i->gravity != 0) {
            i->setHVSpeed(i->hspeed + i->gravity * std::cos(i->gravityDirection * kDeg),
                          i->vspeed - i->gravity * std::sin(i->gravityDirection * kDeg));
        }
        if (i->pathIndex >= 0 && i->pathIndex < static_cast<int>(data_->paths.size())) {
            const Path& p = data_->paths[i->pathIndex];
            if (p.points.size() >= 2) {
                // Approximate path length for speed → position progression.
                double len = 0;
                for (size_t k = 1; k < p.points.size(); ++k)
                    len += std::hypot(p.points[k].x - p.points[k - 1].x, p.points[k].y - p.points[k - 1].y);
                if (p.closed) len += std::hypot(p.points.front().x - p.points.back().x, p.points.front().y - p.points.back().y);
                len *= i->pathScale;
                if (len > 0) i->pathPosition += i->pathSpeed / len;
                bool ended = false;
                if (i->pathPosition >= 1 || i->pathPosition < 0) {
                    switch (i->pathEndAction) {
                    case 1: i->pathPosition = i->pathPosition - std::floor(i->pathPosition); break;
                    case 2: i->pathPosition = i->pathPosition - std::floor(i->pathPosition); break;
                    case 3: i->pathSpeed = -i->pathSpeed; i->pathPosition = std::max(0.0, std::min(1.0, i->pathPosition)); break;
                    default: i->pathPosition = std::max(0.0, std::min(1.0, i->pathPosition)); ended = true; break;
                    }
                }
                // Locate the point at pathPosition.
                double target = i->pathPosition * len / i->pathScale, acc = 0;
                double px = p.points.back().x, py = p.points.back().y;
                size_t n = p.points.size() + (p.closed ? 1 : 0);
                for (size_t k = 1; k < n; ++k) {
                    const PathPoint& a = p.points[k - 1];
                    const PathPoint& b = p.points[k % p.points.size()];
                    double seg = std::hypot(b.x - a.x, b.y - a.y);
                    if (acc + seg >= target && seg > 0) {
                        double t = (target - acc) / seg;
                        px = a.x + (b.x - a.x) * t;
                        py = a.y + (b.y - a.y) * t;
                        break;
                    }
                    acc += seg;
                }
                const PathPoint& first = p.points.front();
                i->x = i->pathXStart + (px - first.x) * i->pathScale;
                i->y = i->pathYStart + (py - first.y) * i->pathScale;
                if (ended) {
                    i->pathIndex = -1;
                    runEvent(i, i, EvOther, 8);
                }
                continue;
            }
        }
        i->x += i->hspeed;
        i->y += i->vspeed;
    }
}

void Game::runBoundaryEvents() {
    std::vector<Instance*> snapshot = live_;
    for (Instance* i : snapshot) {
        if (i->destroyed || !i->active) continue;
        bool outside = hasEvent(i->objectIndex, EvOther, 0), boundary = hasEvent(i->objectIndex, EvOther, 1);
        if (!outside && !boundary) continue;
        double l, t, r, b;
        bool ok;
        collisionBox(i, i->x, i->y, l, t, r, b, ok);
        if (!ok) {
            l = r = i->x;
            t = b = i->y;
        }
        if (outside && (r < 0 || b < 0 || l >= room_.width || t >= room_.height)) runEvent(i, i, EvOther, 0);
        if (boundary && !i->destroyed && (l < 0 || t < 0 || r >= room_.width || b >= room_.height)) runEvent(i, i, EvOther, 1);
        if (pendingRoom_ >= 0 || pendingRestart_ || pendingEnd_) return;
    }
}

void Game::runCollisions() {
    if (objectsWithEventType_[EvCollision].empty()) return;
    std::vector<Instance*> snapshot = live_;
    std::vector<Instance*> others;
    for (Instance* i : snapshot) {
        if (i->destroyed || !i->active) continue;
        auto& idx = objectEventIndex_[i->objectIndex];
        for (auto& kv : idx) {
            if ((kv.first >> 16) != EvCollision) continue;
            int target = kv.first & 0xFFFF;
            others.clear();
            instancesOf(target, others);
            for (Instance* o : others) {
                if (o == i || o->destroyed || i->destroyed) continue;
                if (!instancesCollide(i, i->x, i->y, o)) continue;
                if (o->solid) {
                    i->x = i->xprevious;
                    i->y = i->yprevious;
                }
                runEvent(i, o, EvCollision, target);
                if (o->solid && !i->destroyed) {
                    i->x += i->hspeed;
                    i->y += i->vspeed;
                    if (instancesCollide(i, i->x, i->y, o)) {
                        i->x = i->xprevious;
                        i->y = i->yprevious;
                    }
                }
            }
        }
        if (pendingRoom_ >= 0 || pendingRestart_ || pendingEnd_) return;
    }
}

void Game::advanceAnimation() {
    std::vector<Instance*> snapshot = live_;
    for (Instance* i : snapshot) {
        if (i->destroyed || !i->active) continue;
        i->imageIndex += i->imageSpeed;
        Sprite* s = sprite(i->spriteIndex);
        double count = s ? static_cast<double>(s->frames.size()) : 0.0;
        // The animation ends when it runs past either end (image_speed may be negative).
        bool wrapped = false;
        if (count > 0 && i->imageIndex >= count) {
            i->imageIndex -= count;
            wrapped = true;
        } else if (count > 0 && i->imageIndex < 0 && i->imageSpeed < 0) {
            i->imageIndex += count;
            wrapped = true;
        }
        if (wrapped && hasEvent(i->objectIndex, EvOther, 7)) runEvent(i, i, EvOther, 7);
    }
}

void Game::runOtherEventAll(int sub) {
    std::vector<Instance*> snapshot = live_;
    for (Instance* i : snapshot) {
        if (i->destroyed || !i->active) continue;
        if (hasEvent(i->objectIndex, EvOther, sub)) runEvent(i, i, EvOther, sub);
    }
}

// ---------------------------------------------------------------- sprites & collisions

Sprite* Game::sprite(int index) {
    if (index < 0 || index >= static_cast<int>(data_->sprites.size())) return nullptr;
    Sprite& s = data_->sprites[index];
    if (!s.exists) return nullptr;
    data_->ensureSprite(index);
    return &s;
}

Background* Game::background(int index) {
    if (index < 0 || index >= static_cast<int>(data_->backgrounds.size())) return nullptr;
    Background& b = data_->backgrounds[index];
    if (!b.exists) return nullptr;
    data_->ensureBackground(index);
    return &b;
}

Font* Game::fontAsset(int index) {
    if (index >= 0 && index < static_cast<int>(data_->fonts.size()) && data_->fonts[index].exists)
        return &data_->fonts[index];
    return defaultFont();
}

Font* Game::defaultFont() {
    if (!defaultFontTried_) {
        defaultFontTried_ = true;
        auto f = std::make_unique<Font>();
        if (platform_.rasterizeFont("Arial", 12, false, false, 32, 255, *f)) {
            f->exists = true;
            f->name = "default";
            defaultFont_ = std::move(f);
        }
    }
    if (defaultFont_) return defaultFont_.get();
    for (auto& f : data_->fonts)
        if (f.exists) return &f;
    return nullptr;
}

int Game::addFont(Font&& f) {
    f.exists = true;
    data_->fonts.push_back(std::move(f));
    return static_cast<int>(data_->fonts.size() - 1);
}

void Game::loadSoundIfNeeded(int index) {
    if (index < 0 || index >= static_cast<int>(data_->sounds.size())) return;
    if (static_cast<int>(soundUploaded_.size()) <= index) soundUploaded_.resize(data_->sounds.size() + 64, false);
    if (soundUploaded_[index]) return;
    data_->ensureSound(index);
    Sound& s = data_->sounds[index];
    soundUploaded_[index] = true;
    if (!s.exists) return;
    if (!s.data.empty()) platform_.soundLoad(index, std::string(), s.data, s.extension, s.kind);
    else if (!s.sourcePath.empty()) platform_.soundLoad(index, resolvePath(s.sourcePath), {}, s.extension, s.kind);
}

void Game::soundPlay(int index, bool loop) {
    if (index < 0 || index >= static_cast<int>(data_->sounds.size()) || !data_->sounds[index].exists) return;
    loadSoundIfNeeded(index);
    const Sound& s = data_->sounds[index];
    if (s.kind == 1) {
        if (currentMusic_ >= 0 && currentMusic_ != index) platform_.soundStop(currentMusic_);
        currentMusic_ = index;
    }
    platform_.soundPlay(index, loop, s.volume);
}

bool Game::soundReplace(int index, const std::string& gmPath, int kind) {
    if (index < 0 || index >= static_cast<int>(data_->sounds.size())) return false;
    data_->ensureSound(index);
    Sound& s = data_->sounds[index];
    std::string path = resolvePath(gmPath);
    struct stat st;
    bool exists = stat(path.c_str(), &st) == 0;
    if (!exists) warnOnce("snd:" + gmPath, "sonido no encontrado: " + gmPath);
    platform_.soundStop(index);
    s.data.clear();
    s.sourcePath = path;
    s.kind = kind;
    size_t dot = path.find_last_of('.');
    s.extension = dot == std::string::npos ? std::string() : path.substr(dot);
    if (static_cast<int>(soundUploaded_.size()) <= index) soundUploaded_.resize(data_->sounds.size() + 64, false);
    soundUploaded_[index] = true;
    platform_.soundLoad(index, path, {}, s.extension, kind);
    return exists;
}

int Game::addSprite(Sprite&& s) {
    s.exists = true;
    s.loaded = true;
    data_->sprites.push_back(std::move(s));
    return static_cast<int>(data_->sprites.size() - 1);
}

int Game::addBackground(Background&& b) {
    b.exists = true;
    b.loaded = true;
    data_->backgrounds.push_back(std::move(b));
    return static_cast<int>(data_->backgrounds.size() - 1);
}

void Game::collisionBox(Instance* inst, double x, double y, double& l, double& t, double& r, double& b, bool& ok) {
    int maskSprite = inst->maskIndex >= 0 ? inst->maskIndex : inst->spriteIndex;
    Sprite* s = sprite(maskSprite);
    ok = s && !s->masks.empty() && !s->frames.empty();
    if (!ok) {
        l = r = x;
        t = b = y;
        return;
    }
    const CollisionMask& m = s->masks[s->perFrameMasks ? std::min<size_t>(static_cast<size_t>(std::max(0, gmRoundInt(std::floor(inst->imageIndex)))) % s->frames.size(), s->masks.size() - 1) : 0];
    double xs = inst->imageXscale, ys = inst->imageYscale;
    if (inst->imageAngle == 0) {
        double x1 = x + (m.left - s->xorigin) * xs, x2 = x + (m.right + 1 - s->xorigin) * xs;
        double y1 = y + (m.top - s->yorigin) * ys, y2 = y + (m.bottom + 1 - s->yorigin) * ys;
        l = std::min(x1, x2);
        r = std::max(x1, x2) - 1;
        t = std::min(y1, y2);
        b = std::max(y1, y2) - 1;
    } else {
        double a = inst->imageAngle * kDeg, cs = std::cos(a), sn = std::sin(a);
        double us[2] = {(m.left - s->xorigin) * xs, (m.right + 1 - s->xorigin) * xs};
        double vs[2] = {(m.top - s->yorigin) * ys, (m.bottom + 1 - s->yorigin) * ys};
        l = t = 1e300;
        r = b = -1e300;
        for (double u : us)
            for (double v : vs) {
                double px = x + u * cs + v * sn, py = y - u * sn + v * cs;
                l = std::min(l, px);
                r = std::max(r, px);
                t = std::min(t, py);
                b = std::max(b, py);
            }
        r -= 1;
        b -= 1;
    }
    l = std::round(l);
    t = std::round(t);
    r = std::round(r);
    b = std::round(b);
}

// Is room point (px, py) covered by the instance's mask?
bool Game::pointInInstance(Instance* inst, double px, double py) {
    double l, t, r, b;
    bool ok;
    collisionBox(inst, inst->x, inst->y, l, t, r, b, ok);
    if (!ok) return false;
    if (px < l || px > r + 1 || py < t || py > b + 1) return false;
    int maskSprite = inst->maskIndex >= 0 ? inst->maskIndex : inst->spriteIndex;
    Sprite* s = sprite(maskSprite);
    const CollisionMask& m = s->masks[s->perFrameMasks ? std::min<size_t>(static_cast<size_t>(std::max(0, gmRoundInt(std::floor(inst->imageIndex)))) % s->frames.size(), s->masks.size() - 1) : 0];
    double dx = px - inst->x, dy = py - inst->y;
    double a = inst->imageAngle * kDeg, cs = std::cos(a), sn = std::sin(a);
    double u = (dx * cs - dy * sn) / (inst->imageXscale != 0 ? inst->imageXscale : 1) + s->xorigin;
    double v = (dx * sn + dy * cs) / (inst->imageYscale != 0 ? inst->imageYscale : 1) + s->yorigin;
    int iu = static_cast<int>(std::floor(u)), iv = static_cast<int>(std::floor(v));
    if (iu < m.left || iu > m.right || iv < m.top || iv > m.bottom) return false;
    if (iu < 0 || iv < 0 || iu >= m.width || iv >= m.height) return false;
    return m.bits[static_cast<size_t>(iv) * m.width + iu] != 0;
}

bool Game::instancesCollide(Instance* a, double ax, double ay, Instance* b) {
    double al, at, ar, ab, bl, bt, br, bb;
    bool aok, bok;
    collisionBox(a, ax, ay, al, at, ar, ab, aok);
    collisionBox(b, b->x, b->y, bl, bt, br, bb, bok);
    if (!aok || !bok) return false;
    double l = std::max(al, bl), r = std::min(ar, br), t = std::max(at, bt), btm = std::min(ab, bb);
    if (l > r || t > btm) return false;
    // Precise check over the overlap, sampling pixel centres.
    double savedX = a->x, savedY = a->y;
    a->x = ax;
    a->y = ay;
    bool hit = false;
    for (double y = t; y <= btm && !hit; y += 1)
        for (double x = l; x <= r && !hit; x += 1)
            if (pointInInstance(a, x + 0.5, y + 0.5) && pointInInstance(b, x + 0.5, y + 0.5)) hit = true;
    a->x = savedX;
    a->y = savedY;
    return hit;
}

bool Game::rectInInstance(Instance* inst, double l, double t, double r, double b, bool precise) {
    double il, it, ir, ib;
    bool ok;
    collisionBox(inst, inst->x, inst->y, il, it, ir, ib, ok);
    if (!ok) return false;
    double x1 = std::max(l, il), x2 = std::min(r, ir), y1 = std::max(t, it), y2 = std::min(b, ib);
    if (x1 > x2 || y1 > y2) return false;
    if (!precise) return true;
    for (double y = std::floor(y1); y <= y2; y += 1)
        for (double x = std::floor(x1); x <= x2; x += 1)
            if (pointInInstance(inst, x + 0.5, y + 0.5)) return true;
    return false;
}

bool Game::lineInInstance(Instance* inst, double x1, double y1, double x2, double y2, bool precise) {
    double il, it, ir, ib;
    bool ok;
    collisionBox(inst, inst->x, inst->y, il, it, ir, ib, ok);
    if (!ok) return false;
    double steps = std::max(std::abs(x2 - x1), std::abs(y2 - y1));
    int n = static_cast<int>(std::ceil(steps)) + 1;
    for (int k = 0; k <= n; ++k) {
        double tt = n ? static_cast<double>(k) / n : 0;
        double px = x1 + (x2 - x1) * tt, py = y1 + (y2 - y1) * tt;
        if (px < il || px > ir + 1 || py < it || py > ib + 1) continue;
        if (!precise || pointInInstance(inst, px, py)) return true;
    }
    return false;
}

// ---------------------------------------------------------------- rooms

void Game::computeWindowSize() {
    int w = room_.width, h = room_.height;
    if (room_.viewsEnabled) {
        int mw = 0, mh = 0;
        bool any = false;
        for (auto& v : room_.views) {
            if (!v.visible) continue;
            any = true;
            mw = std::max(mw, static_cast<int>(v.xport + v.wport));
            mh = std::max(mh, static_cast<int>(v.yport + v.hport));
        }
        if (any) {
            w = mw;
            h = mh;
        }
    }
    windowW_ = std::max(1, w);
    windowH_ = std::max(1, h);
    fb_.resize(windowW_, windowH_);
}

void Game::loadRoom(int index) {
    if (index < 0 || index >= static_cast<int>(data_->rooms.size()) || !data_->rooms[index].exists) {
        error("room_goto a una sala inexistente " + std::to_string(index));
        return;
    }
    // Room end events for the current room.
    if (room_.index >= 0) {
        runOtherEventAll(5);
    }
    pendingRoom_ = -1;
    // Keep persistent instances, store persistent rooms.
    std::vector<std::unique_ptr<Instance>> keep;
    std::vector<std::unique_ptr<Instance>> roomInstances;
    for (auto& up : owned_) {
        if (up->destroyed) continue;
        if (up->persistent) keep.push_back(std::move(up));
        else roomInstances.push_back(std::move(up));
    }
    owned_.clear();
    live_.clear();
    byId_.clear();
    for (auto& list : byObject_) list.clear();
    if (room_.index >= 0 && room_.persistent) {
        RoomState stored = std::move(room_);
        stored.instances = std::move(roomInstances);
        storedRooms_.push_back(std::move(stored));
    }
    roomInstances.clear();

    bool restored = false;
    RoomState next;
    for (auto it = storedRooms_.begin(); it != storedRooms_.end(); ++it) {
        if (it->index == index) {
            next = std::move(*it);
            storedRooms_.erase(it);
            restored = true;
            break;
        }
    }
    data_->ensureRoom(index);
    const Room& rd = data_->rooms[index];
    if (!restored) {
        next.index = index;
        next.width = rd.width;
        next.height = rd.height;
        next.speed = rd.speed;
        next.persistent = rd.persistent;
        next.caption = rd.caption;
        next.colour = rd.colour;
        next.showColour = rd.clearScreen;
        for (int k = 0; k < 8; ++k) {
            const RoomBackground& b = rd.backgrounds[k];
            RoomBackgroundState& s = next.backgrounds[k];
            s.visible = b.visible;
            s.foreground = b.foreground;
            s.index = b.index;
            s.x = b.x;
            s.y = b.y;
            s.htiled = b.tileH;
            s.vtiled = b.tileV;
            s.hspeed = b.hspeed;
            s.vspeed = b.vspeed;
            if (b.stretch) {
                if (Background* bg = background(b.index)) {
                    if (bg->image.width > 0) s.xscale = static_cast<double>(rd.width) / bg->image.width;
                    if (bg->image.height > 0) s.yscale = static_cast<double>(rd.height) / bg->image.height;
                }
            }
        }
        next.viewsEnabled = rd.viewsEnabled;
        for (int k = 0; k < 8; ++k) {
            const RoomView& v = rd.views[k];
            ViewState& s = next.views[k];
            s.visible = v.visible;
            s.xview = v.viewX;
            s.yview = v.viewY;
            s.wview = v.viewW;
            s.hview = v.viewH;
            s.xport = v.portX;
            s.yport = v.portY;
            s.wport = v.portW;
            s.hport = v.portH;
            s.hborder = v.hborder;
            s.vborder = v.vborder;
            s.hspeed = v.hspeed;
            s.vspeed = v.vspeed;
            s.object = v.follow;
        }
        next.tiles.reserve(rd.tiles.size());
        for (auto& t : rd.tiles) {
            TileState ts;
            ts.id = t.id;
            ts.background = t.background;
            ts.x = t.x;
            ts.y = t.y;
            ts.left = t.tileX;
            ts.top = t.tileY;
            ts.width = t.width;
            ts.height = t.height;
            ts.depth = t.depth;
            next.tiles.push_back(ts);
        }
    }
    room_ = std::move(next);
    // Re-register stored room instances first, then persistent ones.
    auto adopt = [&](std::unique_ptr<Instance> up) {
        Instance* i = up.get();
        if (Instance* existing = findInstance(i->id)) existing->destroyed = true;
        owned_.push_back(std::move(up));
        live_.push_back(i);
        byId_[i->id] = i;
        if (i->objectIndex >= 0 && i->objectIndex < static_cast<int>(byObject_.size())) byObject_[i->objectIndex].push_back(i);
    };
    for (auto& up : room_.instances) adopt(std::move(up));
    room_.instances.clear();
    for (auto& up : keep) adopt(std::move(up));
    cleanupDestroyed();
    std::stable_sort(live_.begin(), live_.end(), [](Instance* a, Instance* b) { return a->order < b->order; });

    computeWindowSize();
    for (int k = 0; k < 256; ++k) {
        input_.pressed[k] = input_.released[k] = false;
    }
    particles_->clearEffects();

    std::vector<std::pair<Instance*, const RoomInstance*>> created;
    if (!restored) {
        for (auto& ri : rd.instances) {
            if (findInstance(ri.id)) continue;
            Instance* i = createInstance(ri.x, ri.y, ri.object, ri.id, false);
            if (i) created.emplace_back(i, &ri);
        }
        for (auto& pr : created) {
            Instance* i = pr.first;
            if (i->destroyed) continue;
            if (!pr.second->creationCode.empty()) {
                Code* code = compileCached(pr.second->creationCode, rd.name + " instancia " + std::to_string(i->id));
                runCode(code, i, i, -1, 0, i->objectIndex);
            }
            if (!i->destroyed) runEvent(i, i, EvCreate, 0);
        }
    }
    if (!gameStarted_) {
        gameStarted_ = true;
        runOtherEventAll(2);
    }
    if (!restored && !rd.creationCode.empty()) {
        Code* code = compileCached(rd.creationCode, rd.name + " código de sala");
        runCode(code, &dummy_, &dummy_, -1, 0, -1);
    }
    runOtherEventAll(4);
    if (pendingRoom_ < 0 && !pendingRestart_ && !pendingEnd_) {
        drawScreen();
        present();
    }
}

void Game::handlePending() {
    if (!pendingLoad_.empty() && !pendingEnd_) {
        std::string path;
        path.swap(pendingLoad_);
        if (loadState(path)) return;
    }
    int guard = 0;
    while ((pendingRoom_ >= 0 || pendingRestart_) && !pendingEnd_ && guard++ < 16) {
        if (pendingRestart_) {
            pendingRestart_ = false;
            for (Instance* i : live_) i->destroyed = true;
            cleanupDestroyed();
            storedRooms_.clear();
            room_ = RoomState();
            gameStarted_ = false;
            platform_.soundStopAll();
            loadRoom(data_->roomOrder.empty() ? 0 : data_->roomOrder[0]);
            continue;
        }
        int target = pendingRoom_;
        pendingRoom_ = -1;
        loadRoom(target);
    }
}

// The runner's own keys from Global Game Settings: Esc ends the game, F5 saves and F6
// loads (FGplay keeps one save file per game folder for them).
void Game::handleRunnerKeys() {
    const Settings& s = data_->settings;
    if (s.escCloseGame && input_.pressed[27]) endGame();
    if (s.f5SaveF6Load && input_.pressed[116]) saveState("fgplay-f5.gm8sav");
    if (s.f5SaveF6Load && input_.pressed[117]) {
        if (gameFiles_.isFile("fgplay-f5.gm8sav")) requestLoad("fgplay-f5.gm8sav");
    }
}

// ---------------------------------------------------------------- drawing

void Game::drawInstanceDefault(Instance* inst) {
    Sprite* s = sprite(inst->spriteIndex);
    if (!s || s->frames.empty()) return;
    int n = static_cast<int>(s->frames.size());
    int f = static_cast<int>(std::floor(inst->imageIndex)) % n;
    if (f < 0) f += n;
    const Frame& fr = s->frames[f];
    renderer_.drawImage(fr, 0, 0, fr.width, fr.height, inst->x, inst->y, s->xorigin, s->yorigin, inst->imageXscale,
                        inst->imageYscale, inst->imageAngle, inst->imageBlend, inst->imageAlpha);
}

void Game::updateViews() {
    if (!room_.viewsEnabled) return;
    for (auto& v : room_.views) {
        if (!v.visible || v.object < 0) continue;
        Ctx c;
        c.self = &dummy_;
        c.other = &dummy_;
        Instance* t = firstTarget(v.object, c);
        if (!t) continue;
        double nx = v.xview, ny = v.yview;
        double hb = std::min(v.hborder, v.wview / 2), vb = std::min(v.vborder, v.hview / 2);
        if (t->x - hb < nx) nx = t->x - hb;
        else if (t->x + hb > nx + v.wview) nx = t->x + hb - v.wview;
        if (t->y - vb < ny) ny = t->y - vb;
        else if (t->y + vb > ny + v.hview) ny = t->y + vb - v.hview;
        if (nx < 0) nx = 0;
        if (ny < 0) ny = 0;
        if (nx + v.wview > room_.width) nx = std::max(0.0, room_.width - v.wview);
        if (ny + v.hview > room_.height) ny = std::max(0.0, room_.height - v.hview);
        if (v.hspeed >= 0) nx = v.xview + std::max(-v.hspeed, std::min(v.hspeed, nx - v.xview));
        if (v.vspeed >= 0) ny = v.yview + std::max(-v.vspeed, std::min(v.vspeed, ny - v.yview));
        v.xview = nx;
        v.yview = ny;
    }
}

void Game::runDrawEvents() {
    // Background layers that are not foregrounds.
    auto drawBackgrounds = [&](bool foreground) {
        for (auto& b : room_.backgrounds) {
            if (!b.visible || b.foreground != foreground) continue;
            Background* bg = background(b.index);
            if (!bg || bg->image.pixels.empty()) continue;
            renderer_.drawTiled(bg->image, b.x, b.y, b.xscale, b.yscale, b.htiled, b.vtiled, b.blend, b.alpha);
        }
    };
    if (room_.showColour) renderer_.clearRect(static_cast<int>(room_.colour));
    drawBackgrounds(false);

    double vl, vt, vr, vb;
    renderer_.toRoom(0, 0, vl, vt);
    renderer_.toRoom(fb_.width, fb_.height, vr, vb);

    struct Item {
        double depth;
        uint64_t order;
        Instance* inst;
        const TileState* tile;
        const PartSystem* system;
    };
    std::vector<Item> items;
    items.reserve(live_.size() + 256);
    for (Instance* i : live_)
        if (!i->destroyed && i->visible && i->active) items.push_back({i->depth, i->order, i, nullptr, nullptr});
    for (auto& t : room_.tiles) {
        if (!t.visible) continue;
        if (t.x + t.width * t.xscale < vl || t.y + t.height * t.yscale < vt || t.x > vr || t.y > vb) continue;
        items.push_back({t.depth, 0, nullptr, &t, nullptr});
    }
    for (auto& ps : particles_->systems)
        if (ps.alive && ps.autoDraw && !ps.parts.empty()) items.push_back({ps.depth, UINT64_MAX, nullptr, nullptr, &ps});
    std::stable_sort(items.begin(), items.end(), [](const Item& a, const Item& b) {
        if (a.depth != b.depth) return a.depth > b.depth;
        if ((a.tile != nullptr) != (b.tile != nullptr)) return a.tile != nullptr;
        return a.order < b.order;
    });
    for (auto& it : items) {
        if (it.system) {
            particles_->drawSystem(renderer_, *it.system);
            continue;
        }
        if (it.tile) {
            Background* bg = background(it.tile->background);
            if (!bg) continue;
            renderer_.drawImage(bg->image, it.tile->left, it.tile->top, it.tile->width, it.tile->height, it.tile->x,
                                it.tile->y, 0, 0, it.tile->xscale, it.tile->yscale, 0, it.tile->blend, it.tile->alpha);
            continue;
        }
        Instance* i = it.inst;
        if (i->destroyed || !i->visible) continue;
        if (hasEvent(i->objectIndex, EvDraw, 0)) runEvent(i, i, EvDraw, 0);
        else drawInstanceDefault(i);
    }
    drawBackgrounds(true);
}

void Game::drawScreen() {
    if (fb_.width != windowW_ || fb_.height != windowH_) fb_.resize(windowW_, windowH_);
    updateViews();
    if (room_.viewsEnabled) {
        bool any = false;
        renderer_.resetView();
        renderer_.clear(static_cast<int>(data_->settings.clearColour & 0xFFFFFF));
        for (int v = 0; v < 8; ++v) {
            ViewState& vs = room_.views[v];
            if (!vs.visible) continue;
            any = true;
            viewCurrent_ = v;
            renderer_.setView(vs.xview, vs.yview, vs.wview, vs.hview, vs.xport, vs.yport, vs.wport, vs.hport);
            runDrawEvents();
        }
        viewCurrent_ = 0;
        if (any) {
            renderer_.resetView();
            return;
        }
    }
    renderer_.setView(0, 0, room_.width, room_.height, 0, 0, windowW_, windowH_);
    runDrawEvents();
    renderer_.resetView();
}

void Game::present() {
    presented_ = true;
    platform_.presentFrame(fb_.px.data(), fb_.width, fb_.height);
}

void Game::showFirstPicture() {
    if (presented_) return;
    if (fb_.width < 1) fb_.resize(640, 480);  // before the first room: GameMaker's default window
    present();
}

// ---------------------------------------------------------------- loop

void Game::frame() {
    for (Instance* i : live_) {
        i->xprevious = i->x;
        i->yprevious = i->y;
        i->pathPositionPrevious = i->pathPosition;
    }
    auto pending = [&] { return pendingRoom_ >= 0 || pendingRestart_ || pendingEnd_; };
    runStepEvents(1);
    if (pending()) return;
    runAlarms();
    if (pending()) return;
    runKeyboardEvents();  // keyboard, mouse, key press and key release events
    if (pending()) return;
    runStepEvents(0);
    if (pending()) return;
    applyMotion();
    runBoundaryEvents();
    if (pending()) return;
    runCollisions();
    if (pending()) return;
    runStepEvents(2);
    if (pending()) return;
    particles_->update();
    cleanupDestroyed();
    drawScreen();
    for (auto& b : room_.backgrounds) {
        b.x += b.hspeed;
        b.y += b.vspeed;
    }
    advanceAnimation();
    present();
    for (int k = 0; k < 256; ++k) input_.pressed[k] = input_.released[k] = false;
    for (int k = 0; k < 4; ++k) input_.mousePressed[k] = input_.mouseReleased[k] = false;
}

void Game::throttleFrame() {
    double speed = room_.speed > 0 ? room_.speed : 30;
    double frameMs = 1000.0 / speed;
    stepRate_.store(static_cast<int>(speed));
    if (headless_) {
        clockMs_ += frameMs;
        return;
    }
    double now = monotonicMs();
    double step = frameMs / speedFactor_.load();
    if (nextFrameAt_ == 0 || now - nextFrameAt_ > 250) nextFrameAt_ = now;
    nextFrameAt_ += step;
    double wait = nextFrameAt_ - monotonicMs();
    if (wait > 0) std::this_thread::sleep_for(std::chrono::microseconds(static_cast<int64_t>(wait * 1000)));
    double after = monotonicMs();
    fps_ = 1000.0 / std::max(1.0, after - (nextFrameAt_ - step));
}

void Game::run() {
    startTime_ = monotonicMs();
    try {
        for (auto& code : data_->libraryInitCode) {
            if (code.empty()) continue;
            runCode(compileCached(code, "library init"), &dummy_, &dummy_, -1, 0, -1);
        }
        int first = data_->roomOrder.empty() ? 0 : data_->roomOrder[0];
        loadRoom(first);
        handlePending();
        while (!stop_.load() && !pendingEnd_) {
            if (paused_.load()) {
                std::this_thread::sleep_for(std::chrono::milliseconds(20));
                nextFrameAt_ = 0;
                continue;
            }
            processHostInput();
            handleRunnerKeys();
            if (pendingEnd_) break;
            beginStepInput();
            frame();
            handlePending();
            ++frameCount_;
            if (onFrame) onFrame(frameCount_, *this);
            if (maxFrames_ && frameCount_ >= maxFrames_) break;
            throttleFrame();
        }
        if ((pendingEnd_ || stop_.load()) && !aborted_) runGameEnd();
    } catch (const GameQuit&) {
    }
    platform_.soundStopAll();
}

} // namespace gm8
