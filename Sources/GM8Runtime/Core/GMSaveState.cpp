// FGplay GameMaker 8 runtime — game_save / game_load.
//
// GameMaker 8 writes the whole game state to a file: the current room with its
// instances, tiles, backgrounds and views, the rooms marked persistent, global
// variables and a few globals (score, lives, health, the random seed). FGplay keeps
// the same scope in its own format. Variables are stored by name because symbol
// numbers depend on the order in which code was compiled.
#include <cstdio>
#include <cstring>

#include "GMRuntime.h"

namespace gm8 {

namespace {

constexpr char kMagic[8] = {'F', 'G', 'G', 'M', '8', 'S', 'A', 'V'};
constexpr uint32_t kVersion = 1;

class Writer {
public:
    std::vector<uint8_t> out;
    void raw(const void* p, size_t n) {
        const uint8_t* b = static_cast<const uint8_t*>(p);
        out.insert(out.end(), b, b + n);
    }
    void u32(uint32_t v) { raw(&v, 4); }
    void i32(int32_t v) { raw(&v, 4); }
    void u64(uint64_t v) { raw(&v, 8); }
    void f64(double v) { raw(&v, 8); }
    void b(bool v) { out.push_back(v ? 1 : 0); }
    void str(const std::string& s) {
        u32(static_cast<uint32_t>(s.size()));
        raw(s.data(), s.size());
    }
    void value(const Value& v) {
        if (v.isString()) {
            out.push_back(1);
            str(v.str());
        } else {
            out.push_back(0);
            f64(v.real());
        }
    }
};

class Reader {
public:
    Reader(const uint8_t* p, size_t n) : p_(p), n_(n) {}
    bool ok() const { return ok_; }
    void raw(void* dst, size_t n) {
        if (pos_ + n > n_) {
            ok_ = false;
            std::memset(dst, 0, n);
            return;
        }
        std::memcpy(dst, p_ + pos_, n);
        pos_ += n;
    }
    uint32_t u32() { uint32_t v; raw(&v, 4); return v; }
    int32_t i32() { int32_t v; raw(&v, 4); return v; }
    uint64_t u64() { uint64_t v; raw(&v, 8); return v; }
    double f64() { double v; raw(&v, 8); return v; }
    bool b() { uint8_t v; raw(&v, 1); return v != 0; }
    std::string str() {
        uint32_t n = u32();
        if (!ok_ || pos_ + n > n_) {
            ok_ = false;
            return {};
        }
        std::string s(reinterpret_cast<const char*>(p_ + pos_), n);
        pos_ += n;
        return s;
    }
    Value value() {
        uint8_t t;
        raw(&t, 1);
        if (t == 1) return Value(str());
        return Value(f64());
    }

private:
    const uint8_t* p_;
    size_t n_;
    size_t pos_ = 0;
    bool ok_ = true;
};

} // namespace

void Game::writeVars(void* writer, const VarMap& vars) {
    Writer& w = *static_cast<Writer*>(writer);
    w.u32(static_cast<uint32_t>(vars.size()));
    for (auto& kv : vars) {
        w.str(symbolNames_[kv.first]);
        w.value(kv.second.v);
        uint32_t count = kv.second.arr ? static_cast<uint32_t>(kv.second.arr->size()) : 0;
        w.u32(count);
        if (kv.second.arr)
            for (auto& e : *kv.second.arr) {
                w.u32(e.first);
                w.value(e.second);
            }
    }
}

void Game::readVars(void* reader, VarMap& vars) {
    Reader& r = *static_cast<Reader*>(reader);
    uint32_t n = r.u32();
    for (uint32_t k = 0; k < n && r.ok(); ++k) {
        int sym = symbol(r.str());
        Var& v = vars[sym];
        v.v = r.value();
        uint32_t count = r.u32();
        if (count) v.arr = std::make_unique<std::unordered_map<uint32_t, Value>>();
        for (uint32_t e = 0; e < count && r.ok(); ++e) {
            uint32_t key = r.u32();
            (*v.arr)[key] = r.value();
        }
    }
}

static void writeInstance(Game& g, Writer& w, const Instance& i) {
    w.i32(i.id);
    w.i32(i.objectIndex);
    w.b(i.active);
    w.u64(i.order);
    for (double d : {i.x, i.y, i.xprevious, i.yprevious, i.xstart, i.ystart, i.hspeed, i.vspeed, i.speed, i.direction,
                     i.friction, i.gravity, i.gravityDirection, i.imageIndex, i.imageSpeed, i.imageXscale,
                     i.imageYscale, i.imageAngle, i.imageAlpha, i.depth, i.pathPosition, i.pathPositionPrevious,
                     i.pathSpeed, i.pathScale, i.pathOrientation, i.pathXStart, i.pathYStart, i.timelinePosition,
                     i.timelineSpeed})
        w.f64(d);
    for (int v : {i.spriteIndex, i.maskIndex, i.imageBlend, i.pathIndex, i.pathEndAction, i.timelineIndex}) w.i32(v);
    for (bool v : {i.visible, i.solid, i.persistent, i.timelineRunning, i.timelineLoop}) w.b(v);
    for (double a : i.alarm) w.f64(a);
    g.writeVars(&w, i.vars);
}

static std::unique_ptr<Instance> readInstance(Game& g, Reader& r) {
    auto up = std::make_unique<Instance>();
    Instance& i = *up;
    i.id = r.i32();
    i.objectIndex = r.i32();
    i.active = r.b();
    i.order = r.u64();
    for (double* d : {&i.x, &i.y, &i.xprevious, &i.yprevious, &i.xstart, &i.ystart, &i.hspeed, &i.vspeed, &i.speed,
                      &i.direction, &i.friction, &i.gravity, &i.gravityDirection, &i.imageIndex, &i.imageSpeed,
                      &i.imageXscale, &i.imageYscale, &i.imageAngle, &i.imageAlpha, &i.depth, &i.pathPosition,
                      &i.pathPositionPrevious, &i.pathSpeed, &i.pathScale, &i.pathOrientation, &i.pathXStart,
                      &i.pathYStart, &i.timelinePosition, &i.timelineSpeed})
        *d = r.f64();
    for (int* v : {&i.spriteIndex, &i.maskIndex, &i.imageBlend, &i.pathIndex, &i.pathEndAction, &i.timelineIndex})
        *v = r.i32();
    for (bool* v : {&i.visible, &i.solid, &i.persistent, &i.timelineRunning, &i.timelineLoop}) *v = r.b();
    for (double& a : i.alarm) a = r.f64();
    g.readVars(&r, i.vars);
    return up;
}

static void writeRoomState(Game& g, Writer& w, const RoomState& s, const std::vector<const Instance*>& instances) {
    w.i32(s.index);
    w.i32(s.width);
    w.i32(s.height);
    w.i32(s.speed);
    w.b(s.persistent);
    w.str(s.caption);
    w.u32(s.colour);
    w.b(s.showColour);
    for (auto& b : s.backgrounds) {
        w.b(b.visible);
        w.b(b.foreground);
        w.i32(b.index);
        for (double d : {b.x, b.y, b.xscale, b.yscale, b.hspeed, b.vspeed, b.alpha}) w.f64(d);
        w.b(b.htiled);
        w.b(b.vtiled);
        w.i32(b.blend);
    }
    w.b(s.viewsEnabled);
    for (auto& v : s.views) {
        w.b(v.visible);
        for (double d : {v.xview, v.yview, v.wview, v.hview, v.xport, v.yport, v.wport, v.hport, v.angle, v.hborder,
                         v.vborder, v.hspeed, v.vspeed})
            w.f64(d);
        w.i32(v.object);
    }
    w.u32(static_cast<uint32_t>(s.tiles.size()));
    for (auto& t : s.tiles) {
        for (int v : {t.id, t.background, t.left, t.top, t.width, t.height, t.blend}) w.i32(v);
        for (double d : {t.x, t.y, t.depth, t.xscale, t.yscale, t.alpha}) w.f64(d);
        w.b(t.visible);
    }
    w.u32(static_cast<uint32_t>(instances.size()));
    for (const Instance* i : instances) writeInstance(g, w, *i);
}

static void readRoomState(Game& g, Reader& r, RoomState& s) {
    s.index = r.i32();
    s.width = r.i32();
    s.height = r.i32();
    s.speed = r.i32();
    s.persistent = r.b();
    s.caption = r.str();
    s.colour = r.u32();
    s.showColour = r.b();
    for (auto& b : s.backgrounds) {
        b.visible = r.b();
        b.foreground = r.b();
        b.index = r.i32();
        for (double* d : {&b.x, &b.y, &b.xscale, &b.yscale, &b.hspeed, &b.vspeed, &b.alpha}) *d = r.f64();
        b.htiled = r.b();
        b.vtiled = r.b();
        b.blend = r.i32();
    }
    s.viewsEnabled = r.b();
    for (auto& v : s.views) {
        v.visible = r.b();
        for (double* d : {&v.xview, &v.yview, &v.wview, &v.hview, &v.xport, &v.yport, &v.wport, &v.hport, &v.angle,
                          &v.hborder, &v.vborder, &v.hspeed, &v.vspeed})
            *d = r.f64();
        v.object = r.i32();
    }
    uint32_t tiles = r.u32();
    s.tiles.clear();
    for (uint32_t k = 0; k < tiles && r.ok(); ++k) {
        TileState t;
        for (int* v : {&t.id, &t.background, &t.left, &t.top, &t.width, &t.height, &t.blend}) *v = r.i32();
        for (double* d : {&t.x, &t.y, &t.depth, &t.xscale, &t.yscale, &t.alpha}) *d = r.f64();
        t.visible = r.b();
        s.tiles.push_back(t);
    }
    uint32_t count = r.u32();
    s.instances.clear();
    for (uint32_t k = 0; k < count && r.ok(); ++k) s.instances.push_back(readInstance(g, r));
}

bool Game::saveState(const std::string& gmPath) {
    Writer w;
    w.raw(kMagic, sizeof kMagic);
    w.u32(kVersion);
    w.u32(data_->gameId);
    std::vector<const Instance*> current;
    for (Instance* i : live_)
        if (!i->destroyed) current.push_back(i);
    writeRoomState(*this, w, room_, current);
    w.u32(static_cast<uint32_t>(storedRooms_.size()));
    for (auto& stored : storedRooms_) {
        std::vector<const Instance*> list;
        for (auto& up : stored.instances) list.push_back(up.get());
        writeRoomState(*this, w, stored, list);
    }
    writeVars(&w, globals_);
    std::vector<std::string> declared;
    for (size_t k = 0; k < globalvarFlags_.size(); ++k)
        if (globalvarFlags_[k]) declared.push_back(symbolNames_[k]);
    w.u32(static_cast<uint32_t>(declared.size()));
    for (auto& name : declared) w.str(name);
    w.i32(nextInstanceId_);
    w.u64(nextOrder_);
    w.i32(nextTileId_);
    for (double d : {score_, lives_, health_}) w.f64(d);
    w.i32(transitionKind_);
    w.i32(transitionSteps_);
    w.i32(cursorSprite_);
    w.u32(randSeed_);
    return writeFile(gmPath, std::string(w.out.begin(), w.out.end()));
}

bool Game::loadState(const std::string& gmPath) {
    std::string path = resolvePath(gmPath);
    FILE* f = std::fopen(path.c_str(), "rb");
    if (!f) {
        error("game_load no encuentra " + gmPath);
        return false;
    }
    std::vector<uint8_t> bytes;
    uint8_t buf[65536];
    size_t got;
    while ((got = std::fread(buf, 1, sizeof buf, f)) > 0) bytes.insert(bytes.end(), buf, buf + got);
    std::fclose(f);
    Reader r(bytes.data(), bytes.size());
    char magic[8];
    r.raw(magic, sizeof magic);
    if (std::memcmp(magic, kMagic, sizeof kMagic) != 0 || r.u32() != kVersion) {
        error("game_load: " + gmPath + " no es una partida guardada por FGplay");
        return false;
    }
    r.u32();  // game id (informative)
    RoomState current;
    readRoomState(*this, r, current);
    std::vector<RoomState> stored(r.u32());
    for (auto& s : stored) {
        if (!r.ok()) break;
        readRoomState(*this, r, s);
    }
    VarMap globals;
    readVars(&r, globals);
    std::vector<std::string> declared(r.u32());
    for (auto& name : declared) name = r.str();
    int nextId = r.i32();
    uint64_t nextOrder = r.u64();
    int nextTile = r.i32();
    double score = r.f64(), lives = r.f64(), health = r.f64();
    int transitionKind = r.i32(), transitionSteps = r.i32(), cursor = r.i32();
    uint32_t seed = r.u32();
    if (!r.ok() || current.index < 0 || current.index >= static_cast<int>(data_->rooms.size())) {
        error("game_load: " + gmPath + " está dañado");
        return false;
    }

    // Replace the whole state; no events run, as in GameMaker.
    for (Instance* i : live_) i->destroyed = true;
    cleanupDestroyed();
    room_ = std::move(current);
    storedRooms_ = std::move(stored);
    globals_ = std::move(globals);
    globalvarFlags_.clear();
    for (auto& name : declared) declareGlobalvar(symbol(name));
    for (auto& up : room_.instances) {
        Instance* i = up.get();
        if (i->objectIndex < 0 || i->objectIndex >= static_cast<int>(data_->objects.size())) continue;
        owned_.push_back(std::move(up));
        live_.push_back(i);
        byId_[i->id] = i;
        byObject_[i->objectIndex].push_back(i);
    }
    room_.instances.clear();
    std::stable_sort(live_.begin(), live_.end(), [](Instance* a, Instance* b) { return a->order < b->order; });
    for (auto& list : byObject_)
        std::stable_sort(list.begin(), list.end(), [](Instance* a, Instance* b) { return a->order < b->order; });
    data_->ensureRoom(room_.index);
    nextInstanceId_ = nextId;
    nextOrder_ = nextOrder;
    nextTileId_ = nextTile;
    score_ = score;
    lives_ = lives;
    health_ = health;
    transitionKind_ = transitionKind;
    transitionSteps_ = transitionSteps;
    cursorSprite_ = cursor;
    randSeed_ = seed;
    pendingRoom_ = -1;
    hoveredInstances.clear();
    particles_->clearEffects();
    computeWindowSize();
    for (int k = 0; k < 256; ++k) input_.pressed[k] = input_.released[k] = false;
    return true;
}

} // namespace gm8
