// FGplay GameMaker 8 runtime — core builtin functions (math, strings, instances, rooms).
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <chrono>
#include <cstdlib>

#include "GMBuiltinVars.h"
#include "GMFunctionsCommon.h"
#include "GMRuntime.h"

namespace gm8 {

std::string realToString(double v) {
    char buf[64];
    if (std::isnan(v)) return "nan";
    if (std::isinf(v)) return v > 0 ? "inf" : "-inf";
    if (v == std::floor(v)) std::snprintf(buf, sizeof buf, "%.0f", v);
    else std::snprintf(buf, sizeof buf, "%.2f", v);
    return buf;
}

namespace {

constexpr double kPi = 3.14159265358979323846;

// ---------------------------------------------------------------- math
FN(abs) { return Value(std::abs(R(0))); }
FN(sign) { double v = R(0); return Value(v > 0 ? 1.0 : (v < 0 ? -1.0 : 0.0)); }
FN(round) { return Value(gmRound(R(0))); }
FN(floor) { return Value(std::floor(R(0))); }
FN(ceil) { return Value(std::ceil(R(0))); }
FN(frac) { double v = R(0); return Value(v - (v < 0 ? std::ceil(v) : std::floor(v))); }
FN(sqrt) { double v = R(0); if (v < 0) throw GMLError("sqrt de número negativo"); return Value(std::sqrt(v)); }
FN(sqr) { return Value(R(0) * R(0)); }
FN(power) { return Value(std::pow(R(0), R(1))); }
FN(exp) { return Value(std::exp(R(0))); }
FN(ln) { return Value(std::log(R(0))); }
FN(log2) { return Value(std::log2(R(0))); }
FN(log10) { return Value(std::log10(R(0))); }
FN(logn) { return Value(std::log(R(1)) / std::log(R(0))); }
FN(sin) { return Value(std::sin(R(0))); }
FN(cos) { return Value(std::cos(R(0))); }
FN(tan) { return Value(std::tan(R(0))); }
FN(arcsin) { return Value(std::asin(R(0))); }
FN(arccos) { return Value(std::acos(R(0))); }
FN(arctan) { return Value(std::atan(R(0))); }
FN(arctan2) { return Value(std::atan2(R(0), R(1))); }
FN(degtorad) { return Value(R(0) * kPi / 180.0); }
FN(radtodeg) { return Value(R(0) * 180.0 / kPi); }
FN(min) {
    if (n == 0) return Value(0.0);
    const Value* best = &a[0];
    for (int k = 1; k < n; ++k) {
        const Value& v = a[k];
        if (best->isReal() && v.isReal()) { if (v.real() < best->real()) best = &v; }
        else if (best->isString() && v.isString()) { if (v.str() < best->str()) best = &v; }
        else if (v.isReal()) best = &v;
    }
    return *best;
}
FN(max) {
    if (n == 0) return Value(0.0);
    const Value* best = &a[0];
    for (int k = 1; k < n; ++k) {
        const Value& v = a[k];
        if (best->isReal() && v.isReal()) { if (v.real() > best->real()) best = &v; }
        else if (best->isString() && v.isString()) { if (v.str() > best->str()) best = &v; }
        else if (v.isString()) best = &v;
    }
    return *best;
}
FN(mean) { double s = 0; for (int k = 0; k < n; ++k) s += a[k].real(); return Value(n ? s / n : 0.0); }
FN(median) {
    std::vector<double> v;
    for (int k = 0; k < n; ++k) v.push_back(a[k].real());
    if (v.empty()) return Value(0.0);
    std::sort(v.begin(), v.end());
    return Value(v[v.size() / 2]);
}
FN(point_distance) { return Value(std::hypot(R(2) - R(0), R(3) - R(1))); }
FN(point_direction) {
    double d = std::atan2(-(R(3) - R(1)), R(2) - R(0)) * 180.0 / kPi;
    if (d < 0) d += 360;
    return Value(d);
}
FN(lengthdir_x) { return Value(R(0) * std::cos(R(1) * kPi / 180.0)); }
FN(lengthdir_y) { return Value(-R(0) * std::sin(R(1) * kPi / 180.0)); }
FN(is_real) { return Value(n > 0 && a[0].isReal()); }
FN(is_string) { return Value(n > 0 && a[0].isString()); }
FN(random) { return Value(g.randomUnit() * R(0)); }
FN(random_range) { return Value(R(0) + g.randomUnit() * (R(1) - R(0))); }
// irandom(n) in GM8: an integer in [0, n], drawn as floor(next * (n + 1) / 2^32).
static double irandomInt(Game& g, double bound) {
    int64_t b = static_cast<int64_t>(std::floor(std::abs(bound)));
    double v = std::floor(g.nextRandom() * static_cast<double>(b + 1) / 4294967296.0);
    return bound < 0 ? -v : v;
}
FN(irandom) { return Value(irandomInt(g, R(0))); }
FN(irandom_range) {
    double lo = std::floor(std::min(R(0), R(1))), hi = std::floor(std::max(R(0), R(1)));
    return Value(lo + irandomInt(g, hi - lo));
}
FN(choose) { if (n == 0) return Value(0.0); int k = static_cast<int>(irandomInt(g, n - 1)); return a[std::min(k, n - 1)]; }
FN(random_set_seed) { g.setSeed(static_cast<uint32_t>(static_cast<int32_t>(I(0)))); return Value(0.0); }
FN(random_get_seed) { return Value(static_cast<double>(static_cast<int32_t>(g.seed()))); }
FN(randomize) {
    if (!g.isHeadless()) g.setSeed(static_cast<uint32_t>(std::chrono::system_clock::now().time_since_epoch().count()));
    return Value(0.0);
}

// ---------------------------------------------------------------- strings
FN(real) {
    if (n == 0) return Value(0.0);
    if (a[0].isReal()) return a[0];
    std::string s = a[0].str();
    size_t p = 0;
    while (p < s.size() && (s[p] == ' ' || s[p] == '\t')) ++p;
    if (p == s.size()) return Value(0.0);
    char* end = nullptr;
    double v = std::strtod(s.c_str() + p, &end);
    if (end == s.c_str() + p) {
        g.warnOnce("real:" + s, "real() no puede convertir \"" + s + "\"");
        return Value(0.0);
    }
    return Value(v);
}
FN(string) { if (n == 0) return Value(""); return a[0].isString() ? a[0] : Value(realToString(a[0].real())); }
FN(string_format) {
    if (n == 0) return Value("");
    if (a[0].isString()) return a[0];
    int tot = std::max(0, I(1)), dec = std::min(18, I(2));
    char buf[128];
    std::snprintf(buf, sizeof buf, "%*.*f", tot, std::max(0, dec), a[0].real());
    std::string s = buf;
    return Value(s);
}
FN(chr) { return Value(std::string(1, static_cast<char>(I(0) & 0xFF))); }
FN(ord) { std::string s = S(0); return Value(s.empty() ? 0.0 : static_cast<double>(static_cast<unsigned char>(s[0]))); }
FN(string_length) { return Value(static_cast<double>(S(0).size())); }
FN(string_pos) {
    std::string sub = S(0), s = S(1);
    if (sub.empty()) return Value(0.0);
    size_t p = s.find(sub);
    return Value(p == std::string::npos ? 0.0 : static_cast<double>(p + 1));
}
FN(string_copy) {
    std::string s = S(0);
    int index = I(1), count = I(2);
    if (index < 1) index = 1;
    if (count <= 0 || index > static_cast<int>(s.size())) return Value("");
    return Value(s.substr(static_cast<size_t>(index - 1), static_cast<size_t>(count)));
}
FN(string_char_at) {
    std::string s = S(0);
    int index = I(1);
    if (index < 1) index = 1;
    if (index > static_cast<int>(s.size())) return Value("");
    return Value(std::string(1, s[static_cast<size_t>(index - 1)]));
}
FN(string_delete) {
    std::string s = S(0);
    int index = I(1), count = I(2);
    if (index < 1 || count <= 0 || index > static_cast<int>(s.size())) return Value(s);
    s.erase(static_cast<size_t>(index - 1), static_cast<size_t>(count));
    return Value(s);
}
FN(string_insert) {
    std::string sub = S(0), s = S(1);
    int index = I(2);
    if (index < 1) index = 1;
    if (index > static_cast<int>(s.size()) + 1) index = static_cast<int>(s.size()) + 1;
    s.insert(static_cast<size_t>(index - 1), sub);
    return Value(s);
}
FN(string_replace) {
    std::string s = S(0), sub = S(1), rep = S(2);
    if (sub.empty()) return Value(s);
    size_t p = s.find(sub);
    if (p != std::string::npos) s.replace(p, sub.size(), rep);
    return Value(s);
}
FN(string_replace_all) {
    std::string s = S(0), sub = S(1), rep = S(2);
    if (sub.empty()) return Value(s);
    std::string out;
    size_t pos = 0;
    while (true) {
        size_t p = s.find(sub, pos);
        if (p == std::string::npos) break;
        out.append(s, pos, p - pos);
        out += rep;
        pos = p + sub.size();
    }
    out.append(s, pos, std::string::npos);
    return Value(out);
}
FN(string_count) {
    std::string sub = S(0), s = S(1);
    if (sub.empty()) return Value(0.0);
    int count = 0;
    for (size_t p = s.find(sub); p != std::string::npos; p = s.find(sub, p + sub.size())) ++count;
    return Value(count);
}
static unsigned char lowerCp1252(unsigned char c) {
    if (c >= 'A' && c <= 'Z') return static_cast<unsigned char>(c + 32);
    if (c >= 0xC0 && c <= 0xDE && c != 0xD7) return static_cast<unsigned char>(c + 32);
    return c;
}
static unsigned char upperCp1252(unsigned char c) {
    if (c >= 'a' && c <= 'z') return static_cast<unsigned char>(c - 32);
    if (c >= 0xE0 && c <= 0xFE && c != 0xF7) return static_cast<unsigned char>(c - 32);
    return c;
}
FN(string_lower) { std::string s = S(0); for (char& ch : s) ch = static_cast<char>(lowerCp1252(static_cast<unsigned char>(ch))); return Value(s); }
FN(string_upper) { std::string s = S(0); for (char& ch : s) ch = static_cast<char>(upperCp1252(static_cast<unsigned char>(ch))); return Value(s); }
FN(string_repeat) { std::string s = S(0), out; for (int k = 0; k < I(1); ++k) out += s; return Value(out); }
FN(string_letters) {
    std::string out;
    for (unsigned char ch : S(0)) if ((ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z')) out.push_back(static_cast<char>(ch));
    return Value(out);
}
FN(string_digits) { std::string out; for (unsigned char ch : S(0)) if (ch >= '0' && ch <= '9') out.push_back(static_cast<char>(ch)); return Value(out); }
FN(string_lettersdigits) {
    std::string out;
    for (unsigned char ch : S(0))
        if ((ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9')) out.push_back(static_cast<char>(ch));
    return Value(out);
}

// ---------------------------------------------------------------- colours
FN(make_color_rgb) { return Value((I(0) & 0xFF) | ((I(1) & 0xFF) << 8) | ((I(2) & 0xFF) << 16)); }
FN(make_color_hsv) {
    double h = R(0) * 360.0 / 255.0, s = R(1) / 255.0, v = R(2) / 255.0;
    double chroma = v * s, hp = std::fmod(h / 60.0, 6.0);
    if (hp < 0) hp += 6;
    double x = chroma * (1 - std::abs(std::fmod(hp, 2.0) - 1));
    double r = 0, gg = 0, b = 0;
    switch (static_cast<int>(std::floor(hp))) {
    case 0: r = chroma; gg = x; break;
    case 1: r = x; gg = chroma; break;
    case 2: gg = chroma; b = x; break;
    case 3: gg = x; b = chroma; break;
    case 4: r = x; b = chroma; break;
    case 5: r = chroma; b = x; break;
    default: break;
    }
    double m = v - chroma;
    int ir = gmRoundInt((r + m) * 255), ig = gmRoundInt((gg + m) * 255), ib = gmRoundInt((b + m) * 255);
    return Value(ir | (ig << 8) | (ib << 16));
}
FN(color_get_red) { return Value(I(0) & 0xFF); }
FN(color_get_green) { return Value((I(0) >> 8) & 0xFF); }
FN(color_get_blue) { return Value((I(0) >> 16) & 0xFF); }
FN(merge_color) {
    int c1 = I(0), c2 = I(1);
    double t = R(2);
    auto mix = [&](int sh) { return gmRoundInt(((c1 >> sh) & 0xFF) * (1 - t) + ((c2 >> sh) & 0xFF) * t) & 0xFF; };
    return Value(mix(0) | (mix(8) << 8) | (mix(16) << 16));
}

// ---------------------------------------------------------------- instances
FN(instance_create) {
    Instance* i = g.createInstance(R(0), R(1), I(2));
    return Value(i ? i->id : kNoone);
}
FN(instance_destroy) { g.destroyInstance(c.self); return Value(0.0); }
FN(instance_exists) {
    std::vector<Instance*> ts;
    int who = I(0);
    if (who == kNoone) return Value(false);
    g.targets(who, c, ts);
    return Value(!ts.empty());
}
FN(instance_number) { return Value(I(0) == kAll ? static_cast<double>(g.allInstances().size()) : static_cast<double>(g.instanceCount(I(0)))); }
FN(instance_find) {
    std::vector<Instance*> ts;
    g.targets(I(0), c, ts);
    int k = I(1);
    if (k < 0 || k >= static_cast<int>(ts.size())) return Value(kNoone);
    return Value(ts[static_cast<size_t>(k)]->id);
}
FN(instance_nearest) {
    std::vector<Instance*> ts;
    g.targets(I(2), c, ts);
    Instance* best = nullptr;
    double bd = 0;
    for (Instance* i : ts) {
        double d = std::hypot(i->x - R(0), i->y - R(1));
        if (!best || d < bd) { best = i; bd = d; }
    }
    return Value(best ? best->id : kNoone);
}
FN(instance_furthest) {
    std::vector<Instance*> ts;
    g.targets(I(2), c, ts);
    Instance* best = nullptr;
    double bd = 0;
    for (Instance* i : ts) {
        double d = std::hypot(i->x - R(0), i->y - R(1));
        if (!best || d > bd) { best = i; bd = d; }
    }
    return Value(best ? best->id : kNoone);
}
static Instance* placeCollision(Game& g, Ctx& c, double x, double y, int who, bool solidOnly) {
    std::vector<Instance*> ts;
    if (who == kAll || solidOnly) {
        for (Instance* i : g.allInstances())
            if (!i->destroyed && i->active) ts.push_back(i);
    } else {
        g.targets(who, c, ts);
    }
    for (Instance* o : ts) {
        if (o == c.self || o->destroyed) continue;
        if (solidOnly && !o->solid) continue;
        if (g.instancesCollide(c.self, x, y, o)) return o;
    }
    return nullptr;
}
FN(place_meeting) { return Value(placeCollision(g, c, R(0), R(1), I(2), false) != nullptr); }
FN(place_free) { return Value(placeCollision(g, c, R(0), R(1), kAll, true) == nullptr); }
FN(place_empty) { return Value(placeCollision(g, c, R(0), R(1), kAll, false) == nullptr); }
FN(instance_place) { Instance* i = placeCollision(g, c, R(0), R(1), I(2), false); return Value(i ? i->id : kNoone); }
static Instance* pointCollision(Game& g, Ctx& c, double x, double y, int who, bool notme) {
    std::vector<Instance*> ts;
    g.targets(who, c, ts);
    for (Instance* o : ts) {
        if (notme && o == c.self) continue;
        if (g.pointInInstance(o, x, y)) return o;
    }
    return nullptr;
}
FN(position_meeting) { return Value(pointCollision(g, c, R(0), R(1), I(2), false) != nullptr); }
FN(position_empty) { return Value(pointCollision(g, c, R(0), R(1), kAll, false) == nullptr); }
FN(instance_position) { Instance* i = pointCollision(g, c, R(0), R(1), I(2), false); return Value(i ? i->id : kNoone); }
FN(collision_point) { Instance* i = pointCollision(g, c, R(0), R(1), I(2), n > 4 && a[4].truthy()); return Value(i ? i->id : kNoone); }
FN(collision_rectangle) {
    std::vector<Instance*> ts;
    g.targets(I(4), c, ts);
    double l = std::min(R(0), R(2)), r = std::max(R(0), R(2)), t = std::min(R(1), R(3)), b = std::max(R(1), R(3));
    for (Instance* o : ts) {
        if (n > 6 && a[6].truthy() && o == c.self) continue;
        if (g.rectInInstance(o, l, t, r, b, n > 5 && a[5].truthy())) return Value(o->id);
    }
    return Value(kNoone);
}
FN(collision_circle) {
    std::vector<Instance*> ts;
    g.targets(I(3), c, ts);
    double cx = R(0), cy = R(1), rad = R(2);
    for (Instance* o : ts) {
        if (n > 5 && a[5].truthy() && o == c.self) continue;
        double l, t, r, b;
        bool ok;
        g.collisionBox(o, o->x, o->y, l, t, r, b, ok);
        if (!ok) continue;
        double nx = std::max(l, std::min(cx, r + 1)), ny = std::max(t, std::min(cy, b + 1));
        if (std::hypot(nx - cx, ny - cy) <= rad) return Value(o->id);
    }
    return Value(kNoone);
}
FN(collision_line) {
    std::vector<Instance*> ts;
    g.targets(I(4), c, ts);
    for (Instance* o : ts) {
        if (n > 6 && a[6].truthy() && o == c.self) continue;
        if (g.lineInInstance(o, R(0), R(1), R(2), R(3), n > 5 && a[5].truthy())) return Value(o->id);
    }
    return Value(kNoone);
}
FN(instance_change) {
    Instance* s = c.self;
    int obj = I(0);
    if (!s || obj < 0 || obj >= static_cast<int>(g.data().objects.size()) || !g.data().objects[obj].exists) return Value(0.0);
    bool perf = n > 1 && a[1].truthy();
    if (perf) g.runEvent(s, s, EvDestroy, 0);
    g.changeInstanceObject(s, obj);
    if (perf) g.runEvent(s, s, EvCreate, 0);
    return Value(0.0);
}
FN(instance_copy) {
    Instance* s = c.self;
    Instance* i = g.createInstance(s->x, s->y, s->objectIndex, -1, false);
    if (!i) return Value(kNoone);
    int id = i->id;
    uint64_t order = i->order;
    VarMap vars;
    for (auto& kv : s->vars) {
        Var v;
        v.v = kv.second.v;
        if (kv.second.arr) v.arr = std::make_unique<std::unordered_map<uint32_t, Value>>(*kv.second.arr);
        vars[kv.first] = std::move(v);
    }
    Instance copy = Instance();
    (void)copy;
    i->x = s->x; i->y = s->y; i->hspeed = s->hspeed; i->vspeed = s->vspeed; i->speed = s->speed; i->direction = s->direction;
    i->spriteIndex = s->spriteIndex; i->imageIndex = s->imageIndex; i->imageSpeed = s->imageSpeed;
    i->imageXscale = s->imageXscale; i->imageYscale = s->imageYscale; i->imageAngle = s->imageAngle;
    i->imageAlpha = s->imageAlpha; i->imageBlend = s->imageBlend; i->depth = s->depth; i->visible = s->visible;
    i->vars = std::move(vars);
    i->id = id;
    i->order = order;
    if (n > 0 && a[0].truthy()) g.runEvent(i, i, EvCreate, 0);
    return Value(id);
}
static void setActive(Game& g, Ctx& c, int who, bool active, bool notme) {
    for (Instance* i : g.allInstancesIncludingInactive()) {
        if (i->destroyed) continue;
        if (notme && i == c.self) continue;
        bool match = who == kAll || (who >= 0 && who < 100000 && g.objectIsA(i->objectIndex, who)) || i->id == who;
        if (match) i->active = active;
    }
}
FN(instance_deactivate_all) { setActive(g, c, kAll, false, n > 0 && a[0].truthy()); return Value(0.0); }
FN(instance_activate_all) { setActive(g, c, kAll, true, false); return Value(0.0); }
FN(instance_deactivate_object) { setActive(g, c, I(0), false, false); return Value(0.0); }
FN(instance_activate_object) { setActive(g, c, I(0), true, false); return Value(0.0); }
FN(instance_deactivate_region) {
    double l = R(0), t = R(1), w = R(2), h = R(3);
    bool inside = n > 4 && a[4].truthy(), notme = n > 5 && a[5].truthy();
    for (Instance* i : g.allInstancesIncludingInactive()) {
        if (i->destroyed || (notme && i == c.self)) continue;
        double bl, bt, br, bb;
        bool ok;
        g.collisionBox(i, i->x, i->y, bl, bt, br, bb, ok);
        bool in = !(br < l || bl > l + w || bb < t || bt > t + h);
        if (in == inside) i->active = false;
    }
    return Value(0.0);
}
FN(instance_activate_region) {
    double l = R(0), t = R(1), w = R(2), h = R(3);
    bool inside = n > 4 && a[4].truthy();
    for (Instance* i : g.allInstancesIncludingInactive()) {
        if (i->destroyed) continue;
        double bl, bt, br, bb;
        bool ok;
        g.collisionBox(i, i->x, i->y, bl, bt, br, bb, ok);
        bool in = !(br < l || bl > l + w || bb < t || bt > t + h);
        if (in == inside) i->active = true;
    }
    return Value(0.0);
}
FN(position_destroy) {
    std::vector<Instance*> ts;
    g.targets(kAll, c, ts);
    for (Instance* i : ts) if (g.pointInInstance(i, R(0), R(1))) g.destroyInstance(i);
    return Value(0.0);
}

// ---------------------------------------------------------------- movement
FN(motion_set) { c.self->setSpeedDirection(R(1), R(0)); return Value(0.0); }
FN(motion_add) {
    double d = R(0) * kPi / 180.0;
    c.self->setHVSpeed(c.self->hspeed + R(1) * std::cos(d), c.self->vspeed - R(1) * std::sin(d));
    return Value(0.0);
}
FN(move_towards_point) {
    Instance* s = c.self;
    double d = std::atan2(-(R(1) - s->y), R(0) - s->x) * 180.0 / kPi;
    if (d < 0) d += 360;
    s->setSpeedDirection(R(2), d);
    return Value(0.0);
}
FN(distance_to_point) {
    Instance* s = c.self;
    double l, t, r, b;
    bool ok;
    g.collisionBox(s, s->x, s->y, l, t, r, b, ok);
    double x = R(0), y = R(1);
    double dx = x < l ? l - x : (x > r ? x - r : 0), dy = y < t ? t - y : (y > b ? y - b : 0);
    return Value(std::hypot(dx, dy));
}
FN(distance_to_object) {
    Instance* s = c.self;
    std::vector<Instance*> ts;
    g.targets(I(0), c, ts);
    double l1, t1, r1, b1;
    bool ok1;
    g.collisionBox(s, s->x, s->y, l1, t1, r1, b1, ok1);
    double best = 1000000;
    for (Instance* o : ts) {
        if (o == s) continue;
        double l2, t2, r2, b2;
        bool ok2;
        g.collisionBox(o, o->x, o->y, l2, t2, r2, b2, ok2);
        double dx = std::max(0.0, std::max(l1 - r2, l2 - r1)), dy = std::max(0.0, std::max(t1 - b2, t2 - b1));
        best = std::min(best, std::hypot(dx, dy));
    }
    return Value(best);
}
FN(move_random) { (void)n; c.self->x = std::floor(g.randomUnit() * g.room().width); c.self->y = std::floor(g.randomUnit() * g.room().height); return Value(0.0); }
FN(move_snap) {
    double hs = R(0), vs = R(1);
    if (hs > 0) c.self->x = std::round(c.self->x / hs) * hs;
    if (vs > 0) c.self->y = std::round(c.self->y / vs) * vs;
    return Value(0.0);
}
FN(move_wrap) {
    Instance* s = c.self;
    double margin = R(2);
    double w = g.room().width, h = g.room().height;
    if (a[0].truthy()) { if (s->x < -margin) s->x += w + margin * 2; else if (s->x >= w + margin) s->x -= w + margin * 2; }
    if (a[1].truthy()) { if (s->y < -margin) s->y += h + margin * 2; else if (s->y >= h + margin) s->y -= h + margin * 2; }
    return Value(0.0);
}
FN(move_bounce_solid) { c.self->setHVSpeed(-c.self->hspeed, -c.self->vspeed); c.self->x = c.self->xprevious; c.self->y = c.self->yprevious; return Value(0.0); }
FN(move_bounce_all) {
    Instance* s = c.self;
    if (placeCollision(g, c, s->x, s->y, kAll, false)) {
        bool hcol = placeCollision(g, c, s->xprevious + s->hspeed, s->yprevious, kAll, false) != nullptr;
        bool vcol = placeCollision(g, c, s->xprevious, s->yprevious + s->vspeed, kAll, false) != nullptr;
        double h = s->hspeed, v = s->vspeed;
        if (hcol || !vcol) h = -h;
        if (vcol || !hcol) v = -v;
        s->x = s->xprevious;
        s->y = s->yprevious;
        s->setHVSpeed(h, v);
    }
    return Value(0.0);
}
FN(move_contact_solid) {
    Instance* s = c.self;
    double d = R(0) * kPi / 180.0, maxd = R(1) <= 0 ? 1000 : R(1);
    for (int k = 0; k < maxd; ++k) {
        double nx = s->x + std::cos(d), ny = s->y - std::sin(d);
        if (placeCollision(g, c, nx, ny, kAll, true)) break;
        s->x = nx;
        s->y = ny;
    }
    return Value(0.0);
}
FN(move_outside_solid) {
    Instance* s = c.self;
    double d = R(0) * kPi / 180.0, maxd = R(1) <= 0 ? 1000 : R(1);
    for (int k = 0; k < maxd && placeCollision(g, c, s->x, s->y, kAll, true); ++k) {
        s->x += std::cos(d);
        s->y -= std::sin(d);
    }
    return Value(0.0);
}
FN(mp_potential_step_object) {
    Instance* s = c.self;
    double tx = R(0), ty = R(1), sp = R(2);
    int obj = I(3);
    double dist = std::hypot(tx - s->x, ty - s->y);
    if (dist <= sp) {
        if (!placeCollision(g, c, tx, ty, obj, false)) { s->x = tx; s->y = ty; }
        return Value(dist <= 0.0001);
    }
    double base = std::atan2(-(ty - s->y), tx - s->x);
    for (int k = 0; k <= 9; ++k) {
        for (int sgn = -1; sgn <= 1; sgn += 2) {
            double ang = base + sgn * k * (kPi / 18);
            double nx = s->x + sp * std::cos(ang), ny = s->y - sp * std::sin(ang);
            if (!placeCollision(g, c, nx, ny, obj, false)) {
                s->x = nx;
                s->y = ny;
                s->direction = std::fmod(ang * 180 / kPi + 360, 360);
                return Value(0.0);
            }
            if (k == 0) break;
        }
    }
    return Value(0.0);
}
FN(path_start) {
    Instance* s = c.self;
    int p = I(0);
    if (p < 0 || p >= static_cast<int>(g.data().paths.size()) || !g.data().paths[p].exists) return Value(0.0);
    s->pathIndex = p;
    s->pathSpeed = R(1);
    s->pathEndAction = I(2);
    s->pathPosition = s->pathSpeed < 0 ? 1 : 0;
    const Path& path = g.data().paths[p];
    if (n > 3 && a[3].truthy() && !path.points.empty()) {
        s->pathXStart = path.points.front().x;
        s->pathYStart = path.points.front().y;
    } else {
        s->pathXStart = s->x;
        s->pathYStart = s->y;
    }
    s->setHVSpeed(0, 0);
    return Value(0.0);
}
FN(path_end) { c.self->pathIndex = -1; return Value(0.0); }
FN(path_exists) { int p = I(0); return Value(p >= 0 && p < static_cast<int>(g.data().paths.size()) && g.data().paths[p].exists); }

// ---------------------------------------------------------------- rooms & game
FN(room_goto) { g.gotoRoom(I(0)); return Value(0.0); }
FN(room_restart) { g.gotoRoom(g.currentRoom()); return Value(0.0); }
static int roomOrderIndex(Game& g, int room) {
    auto& order = g.data().roomOrder;
    for (size_t k = 0; k < order.size(); ++k) if (order[k] == room) return static_cast<int>(k);
    return -1;
}
FN(room_next) {
    int k = roomOrderIndex(g, I(0));
    auto& order = g.data().roomOrder;
    return Value(k >= 0 && k + 1 < static_cast<int>(order.size()) ? order[static_cast<size_t>(k + 1)] : -1);
}
FN(room_previous) {
    int k = roomOrderIndex(g, I(0));
    auto& order = g.data().roomOrder;
    return Value(k > 0 ? order[static_cast<size_t>(k - 1)] : -1);
}
FN(room_goto_next) {
    int k = roomOrderIndex(g, g.currentRoom());
    auto& order = g.data().roomOrder;
    if (k >= 0 && k + 1 < static_cast<int>(order.size())) g.gotoRoom(order[static_cast<size_t>(k + 1)]);
    return Value(0.0);
}
FN(room_goto_previous) {
    int k = roomOrderIndex(g, g.currentRoom());
    auto& order = g.data().roomOrder;
    if (k > 0) g.gotoRoom(order[static_cast<size_t>(k - 1)]);
    return Value(0.0);
}
FN(room_exists) { int r = I(0); return Value(r >= 0 && r < static_cast<int>(g.data().rooms.size()) && g.data().rooms[r].exists); }
FN(room_get_name) { return Value(g.roomName(I(0))); }
FN(room_set_persistent) {
    int r = I(0);
    if (r < 0 || r >= static_cast<int>(g.data().rooms.size())) return Value(0.0);
    g.data().ensureRoom(r);
    g.data().rooms[r].persistent = a[1].truthy();
    if (r == g.currentRoom()) g.room().persistent = a[1].truthy();
    return Value(0.0);
}
FN(room_set_code) {
    int r = I(0);
    if (r < 0 || r >= static_cast<int>(g.data().rooms.size())) return Value(0.0);
    g.data().ensureRoom(r);
    g.data().rooms[r].creationCode = S(1);
    return Value(0.0);
}
FN(game_end) { g.endGame(); return Value(0.0); }
FN(game_restart) { g.restartGame(); return Value(0.0); }
FN(game_save) { g.saveState(S(0)); return Value(0.0); }
FN(game_load) { g.requestLoad(S(0)); return Value(0.0); }

// ---------------------------------------------------------------- scripts, objects, events
FN(script_execute) { if (n == 0) return Value(0.0); return g.callScript(I(0), c, a + 1, n - 1); }
FN(script_exists) { int s = I(0); return Value(s >= 0 && s < static_cast<int>(g.data().scripts.size()) && g.data().scripts[s].exists); }
FN(script_get_name) { int s = I(0); return Value(s >= 0 && s < static_cast<int>(g.data().scripts.size()) ? g.data().scripts[s].name : std::string()); }
FN(script_get_text) { int s = I(0); return Value(s >= 0 && s < static_cast<int>(g.data().scripts.size()) ? g.data().scripts[s].source : std::string()); }
FN(object_exists) { int o = I(0); return Value(o >= 0 && o < static_cast<int>(g.data().objects.size()) && g.data().objects[o].exists); }
FN(object_get_name) { int o = I(0); return Value(o >= 0 && o < static_cast<int>(g.data().objects.size()) ? g.data().objects[o].name : std::string()); }
FN(object_get_sprite) { int o = I(0); return Value(o >= 0 && o < static_cast<int>(g.data().objects.size()) ? g.data().objects[o].spriteIndex : -1); }
FN(object_get_parent) { int o = I(0); return Value(o >= 0 && o < static_cast<int>(g.data().objects.size()) ? g.data().objects[o].parentIndex : -1); }
FN(object_get_depth) { int o = I(0); return Value(o >= 0 && o < static_cast<int>(g.data().objects.size()) ? g.data().objects[o].depth : 0); }
FN(object_get_visible) { int o = I(0); return Value(o >= 0 && o < static_cast<int>(g.data().objects.size()) && g.data().objects[o].visible); }
FN(object_get_persistent) { int o = I(0); return Value(o >= 0 && o < static_cast<int>(g.data().objects.size()) && g.data().objects[o].persistent); }
FN(object_set_parent) { g.setObjectParent(I(0), I(1)); return Value(0.0); }
FN(object_set_sprite) { int o = I(0); if (o >= 0 && o < static_cast<int>(g.data().objects.size())) g.data().objects[o].spriteIndex = I(1); return Value(0.0); }
FN(object_set_depth) { int o = I(0); if (o >= 0 && o < static_cast<int>(g.data().objects.size())) g.data().objects[o].depth = I(1); return Value(0.0); }
FN(object_set_visible) { int o = I(0); if (o >= 0 && o < static_cast<int>(g.data().objects.size())) g.data().objects[o].visible = a[1].truthy(); return Value(0.0); }
FN(object_set_persistent) { int o = I(0); if (o >= 0 && o < static_cast<int>(g.data().objects.size())) g.data().objects[o].persistent = a[1].truthy(); return Value(0.0); }
FN(object_set_solid) { int o = I(0); if (o >= 0 && o < static_cast<int>(g.data().objects.size())) g.data().objects[o].solid = a[1].truthy(); return Value(0.0); }
FN(object_event_add) { g.addObjectEvent(I(0), I(1), I(2), S(3)); return Value(0.0); }
FN(object_event_clear) { g.clearObjectEvent(I(0), I(1), I(2)); return Value(0.0); }
FN(event_inherited) { g.runInherited(c); return Value(0.0); }
FN(event_perform) { g.performEvent(c, c.self, I(0), I(1)); return Value(0.0); }
FN(event_perform_object) { g.performEvent(c, c.self, I(1), I(2), true, I(0)); return Value(0.0); }
FN(event_user) { g.performEvent(c, c.self, EvOther, 10 + I(0)); return Value(0.0); }
FN(execute_string) {
    Code* code = g.compileCached(S(0), "execute_string");
    return g.runCode(code, c.self, c.other, c.eventType, c.eventSub, c.eventObject, a + 1, n - 1);
}
FN(show_debug_message) { g.platform().log("[GM8] " + S(0)); return Value(0.0); }

} // namespace

void addCoreFunctions(std::vector<BuiltinFunction>& out) {
    const BuiltinFunction table[] = {
        REG(abs, 1, 1), REG(sign, 1, 1), REG(round, 1, 1), REG(floor, 1, 1), REG(ceil, 1, 1), REG(frac, 1, 1),
        REG(sqrt, 1, 1), REG(sqr, 1, 1), REG(power, 2, 2), REG(exp, 1, 1), REG(ln, 1, 1), REG(log2, 1, 1),
        REG(log10, 1, 1), REG(logn, 2, 2), REG(sin, 1, 1), REG(cos, 1, 1), REG(tan, 1, 1), REG(arcsin, 1, 1),
        REG(arccos, 1, 1), REG(arctan, 1, 1), REG(arctan2, 2, 2), REG(degtorad, 1, 1), REG(radtodeg, 1, 1),
        REG(min, 1, -1), REG(max, 1, -1), REG(mean, 1, -1), REG(median, 1, -1), REG(point_distance, 4, 4),
        REG(point_direction, 4, 4), REG(lengthdir_x, 2, 2), REG(lengthdir_y, 2, 2), REG(is_real, 1, 1),
        REG(is_string, 1, 1), REG(random, 1, 1), REG(random_range, 2, 2), REG(irandom, 1, 1),
        REG(irandom_range, 2, 2), REG(choose, 1, -1), REG(random_set_seed, 1, 1), REG(random_get_seed, 0, 0),
        REG(randomize, 0, 0), REG(real, 1, 1), REG(string, 1, 1), REG(string_format, 3, 3), REG(chr, 1, 1),
        REG(ord, 1, 1), REG(string_length, 1, 1), REG(string_pos, 2, 2), REG(string_copy, 3, 3),
        REG(string_char_at, 2, 2), REG(string_delete, 3, 3), REG(string_insert, 3, 3), REG(string_replace, 3, 3),
        REG(string_replace_all, 3, 3), REG(string_count, 2, 2), REG(string_lower, 1, 1), REG(string_upper, 1, 1),
        REG(string_repeat, 2, 2), REG(string_letters, 1, 1), REG(string_digits, 1, 1),
        REG(string_lettersdigits, 1, 1), REG(make_color_rgb, 3, 3), REG(make_color_hsv, 3, 3),
        REG(color_get_red, 1, 1), REG(color_get_green, 1, 1), REG(color_get_blue, 1, 1), REG(merge_color, 3, 3),
        REG(instance_create, 3, 3), REG(instance_destroy, 0, 0), REG(instance_exists, 1, 1),
        REG(instance_number, 1, 1), REG(instance_find, 2, 2), REG(instance_nearest, 3, 3),
        REG(instance_furthest, 3, 3), REG(place_meeting, 3, 3), REG(place_free, 2, 2), REG(place_empty, 2, 2),
        REG(instance_place, 3, 3), REG(position_meeting, 3, 3), REG(position_empty, 2, 2),
        REG(instance_position, 3, 3), REG(collision_point, 5, 5), REG(collision_rectangle, 7, 7),
        REG(collision_circle, 6, 6), REG(collision_line, 7, 7), REG(instance_change, 2, 2), REG(instance_copy, 1, 1),
        REG(instance_deactivate_all, 1, 1), REG(instance_activate_all, 0, 0), REG(instance_deactivate_object, 1, 1),
        REG(instance_activate_object, 1, 1), REG(instance_deactivate_region, 6, 6),
        REG(instance_activate_region, 5, 5), REG(position_destroy, 2, 2), REG(motion_set, 2, 2),
        REG(motion_add, 2, 2), REG(move_towards_point, 3, 3), REG(distance_to_point, 2, 2),
        REG(distance_to_object, 1, 1), REG(move_random, 2, 2), REG(move_snap, 2, 2), REG(move_wrap, 3, 3),
        REG(move_bounce_solid, 1, 1), REG(move_bounce_all, 1, 1), REG(move_contact_solid, 2, 2),
        REG(move_outside_solid, 2, 2), REG(mp_potential_step_object, 4, 4), REG(path_start, 4, 4),
        REG(path_end, 0, 0), REG(path_exists, 1, 1), REG(room_goto, 1, 1), REG(room_restart, 0, 0),
        REG(room_next, 1, 1), REG(room_previous, 1, 1), REG(room_goto_next, 0, 0), REG(room_goto_previous, 0, 0),
        REG(room_exists, 1, 1), REG(room_get_name, 1, 1), REG(room_set_persistent, 2, 2), REG(room_set_code, 2, 2),
        REG(game_end, 0, 0), REG(game_restart, 0, 0), REG(game_save, 1, 1), REG(game_load, 1, 1),
        REG(script_execute, 1, -1), REG(script_exists, 1, 1), REG(script_get_name, 1, 1),
        REG(script_get_text, 1, 1), REG(object_exists, 1, 1), REG(object_get_name, 1, 1),
        REG(object_get_sprite, 1, 1), REG(object_get_parent, 1, 1), REG(object_get_depth, 1, 1),
        REG(object_get_visible, 1, 1), REG(object_get_persistent, 1, 1), REG(object_set_parent, 2, 2),
        REG(object_set_sprite, 2, 2), REG(object_set_depth, 2, 2), REG(object_set_visible, 2, 2),
        REG(object_set_persistent, 2, 2), REG(object_set_solid, 2, 2), REG(object_event_add, 4, 4),
        REG(object_event_clear, 3, 3), REG(event_inherited, 0, 0), REG(event_perform, 2, 2),
        REG(event_perform_object, 3, 3), REG(event_user, 1, 1), REG(execute_string, 1, -1),
        REG(show_debug_message, 1, 1),
    };
    out.insert(out.end(), std::begin(table), std::end(table));
}

const std::vector<BuiltinFunction>& builtinFunctions() {
    static const std::vector<BuiltinFunction> all = [] {
        std::vector<BuiltinFunction> v;
        addCoreFunctions(v);
        addDrawFunctions(v);
        addIOFunctions(v);
        addDialogFunctions(v);
        return v;
    }();
    return all;
}

} // namespace gm8
