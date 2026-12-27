// FGplay GameMaker 8 runtime — particle systems and built-in effects.
// The 14 built-in shapes are generated here as 64×64 alpha images centred on (32, 32). Their
// radial falloff follows measurements of GameMaker 8's own images; the drawing is our own.
#include "GMParticles.h"

#include <algorithm>
#include <cmath>
#include <cstdint>

#include "GMRender.h"
#include "GMRuntime.h"

namespace gm8 {

namespace {

constexpr double kPi = 3.14159265358979323846;

double clamp01(double v) { return v < 0 ? 0 : (v > 1 ? 1 : v); }

// Piecewise-linear profile: knots of (radius in pixels, alpha), radius ascending.
struct Knot { double r, a; };
template <size_t N>
double profile(const Knot (&k)[N], double r) {
    if (r <= k[0].r) return k[0].a;
    for (size_t i = 1; i < N; ++i)
        if (r <= k[i].r) return k[i - 1].a + (k[i].a - k[i - 1].a) * (r - k[i - 1].r) / (k[i].r - k[i - 1].r);
    return k[N - 1].a;
}

// Smooth value noise in [0, 1], tileable over 64 pixels.
double hash01(int x, int y, int seed) {
    uint32_t h = static_cast<uint32_t>(x) * 374761393u + static_cast<uint32_t>(y) * 668265263u + static_cast<uint32_t>(seed) * 2246822519u;
    h = (h ^ (h >> 13)) * 1274126177u;
    return ((h ^ (h >> 16)) & 0xFFFF) / 65535.0;
}

double valueNoise(double x, double y, double cell, int seed) {
    int cells = static_cast<int>(64 / cell);
    double fx = x / cell, fy = y / cell;
    int x0 = static_cast<int>(std::floor(fx)), y0 = static_cast<int>(std::floor(fy));
    double tx = fx - x0, ty = fy - y0;
    tx = tx * tx * (3 - 2 * tx);
    ty = ty * ty * (3 - 2 * ty);
    auto at = [&](int i, int j) { return hash01(((i % cells) + cells) % cells, ((j % cells) + cells) % cells, seed); };
    double top = at(x0, y0) + (at(x0 + 1, y0) - at(x0, y0)) * tx;
    double bottom = at(x0, y0 + 1) + (at(x0 + 1, y0 + 1) - at(x0, y0 + 1)) * tx;
    return top + (bottom - top) * ty;
}

double fractal(double x, double y, int seed) {
    return valueNoise(x, y, 16, seed) * 0.55 + valueNoise(x, y, 8, seed + 1) * 0.3 + valueNoise(x, y, 4, seed + 2) * 0.15;
}

// Edge wobble for the soft blobs: a few low harmonics of the angle.
double wobble(double ang, int seed) {
    double v = 0;
    for (int k = 2; k <= 5; ++k) v += std::sin(k * ang + hash01(k, 0, seed) * 2 * kPi) / k;
    return v;
}

// Rounded box with a soft 1.5 px edge.
double roundBox(double px, double py, double hw, double hh, double radius) {
    double qx = std::abs(px) - (hw - radius), qy = std::abs(py) - (hh - radius);
    double outside = std::hypot(std::max(qx, 0.0), std::max(qy, 0.0)) + std::min(std::max(qx, qy), 0.0) - radius;
    return clamp01(0.5 - outside / 1.5);
}

const Knot kRingEdge[] = {{25, 1}, {28.3, 0}};
const Knot kSphere[] = {{1, 1}, {31.5, 0}};
const Knot kFlareHalo[] = {{0, 0.4}, {6, 0.32}, {10, 0.29}, {14, 0.21}, {18, 0.16}, {22, 0.1}, {26, 0.045}, {30, 0.01}, {31, 0}};
const Knot kSparkGlow[] = {{0, 0.15}, {8, 0.15}, {14, 0.1}, {20, 0.04}, {26, 0}};
const Knot kExplosion[] = {{0, 0.64}, {6, 0.71}, {14, 0.81}, {18, 0.8}, {20, 0.73}, {22, 0.61}, {24, 0.44}, {26, 0.25}, {28, 0.11}, {30, 0}};
const Knot kCloud[] = {{0, 0.18}, {8, 0.22}, {12, 0.16}, {20, 0.11}, {26, 0.055}, {30, 0.01}, {31, 0}};
const Knot kSmoke[] = {{0, 0.93}, {12, 0.9}, {18, 0.78}, {22, 0.63}, {24, 0.48}, {26, 0.27}, {28, 0.09}, {30, 0}};

Frame makeShape(int shape) {
    const int size = 64;
    Frame f;
    f.width = size;
    f.height = size;
    f.pixels.assign(static_cast<size_t>(size) * size, 0);
    // Spark rays: fixed pseudo-random directions and lengths.
    double rayAng[10], rayLen[10];
    for (int k = 0; k < 10; ++k) {
        rayAng[k] = hash01(k, 1, 9) * 2 * kPi;
        rayLen[k] = 12 + hash01(k, 2, 9) * 16;
    }
    for (int y = 0; y < size; ++y) {
        for (int x = 0; x < size; ++x) {
            double px = x + 0.5 - 32, py = y + 0.5 - 32;
            double r = std::hypot(px, py);
            double ang = std::atan2(py, px);
            double a = 0;
            switch (shape) {
            case 0:  // pixel: a 2×2 dot with a faint rim
                a = (std::abs(px) < 1 && std::abs(py) < 1) ? 1 : ((std::abs(px) < 2 && std::abs(py) < 2) ? 0.15 : 0);
                break;
            case 1: a = clamp01(29.3 - r); break;                                // disk
            case 2: a = clamp01((32 - std::max(std::abs(px), std::abs(py))) / 6); break;  // square, soft rim
            case 3: a = std::abs(py) < 4 ? clamp01((28 - std::abs(px)) / 3) : 0; break;  // line
            case 4: {  // star: five points (one up), dim at the centre, brightest round the inner corners
                double t = std::fmod(ang + kPi / 2 + 4 * kPi, 2 * kPi / 5) / (2 * kPi / 5);  // 0 at a point
                double edge = 27 - 16 * (1 - std::abs(1 - 2 * t));
                double tone = (0.27 + 0.33 * clamp01(r / 11)) * (1 - 0.3 * clamp01((r - 11) / 16));
                a = tone * clamp01(0.5 + (edge - r) / 1.5);
                break;
            }
            case 5: a = clamp01(r - 23.2) * clamp01(27.2 - r) * 0.9; break;    // circle
            case 6: a = r < 25 ? std::pow(clamp01((r - 8) / 17), 2) : profile(kRingEdge, r); break;  // ring
            case 7: a = profile(kSphere, r); break;                             // sphere
            case 8: a = std::min(1.0, 0.75 * std::exp(-(r / 8) * (r / 8)) + profile(kFlareHalo, r)); break;  // flare
            case 9: {  // spark: a hot core and thin rays of uneven length
                a = 0.6 * std::exp(-(r / 3.5) * (r / 3.5)) + profile(kSparkGlow, r);
                for (int k = 0; k < 10; ++k) {
                    double along = px * std::cos(rayAng[k]) + py * std::sin(rayAng[k]);
                    double across = std::abs(-px * std::sin(rayAng[k]) + py * std::cos(rayAng[k]));
                    if (along > 0 && along < rayLen[k]) a += 0.9 * (1 - along / rayLen[k]) * clamp01(1.4 - across);
                }
                break;
            }
            case 10: {  // explosion: a lumpy filled blob
                double rr = r * 27 / (28 + 2.5 * wobble(ang, 10));
                a = profile(kExplosion, rr) * (1 + 0.6 * (fractal(x, y, 10) - 0.5));
                break;
            }
            case 11:  // cloud: faint, patchy
                a = std::min(0.45, profile(kCloud, r) * std::pow(fractal(x, y, 11) * 1.6, 2));
                break;
            case 12: {  // smoke: a soft, nearly round puff
                double rr = r * 28 / (28 + 1.5 * wobble(ang, 12));
                a = profile(kSmoke, rr) * (1 + 0.15 * (fractal(x, y, 12) - 0.5));
                break;
            }
            case 13:  // snow: a wide rounded body with short lobes above and below
                a = std::max(roundBox(px, py, 26, 14, 6), roundBox(px, py, 9, 28, 5));
                break;
            default: a = r <= 28 ? 1 : 0; break;
            }
            int av = static_cast<int>(clamp01(a) * 255 + 0.5);
            f.pixels[static_cast<size_t>(y) * size + x] = (static_cast<uint32_t>(av) << 24) | 0xFFFFFF;
        }
    }
    return f;
}

int lerpColour(int c1, int c2, double t) {
    auto ch = [&](int sh) {
        double v = ((c1 >> sh) & 0xFF) * (1 - t) + ((c2 >> sh) & 0xFF) * t;
        return static_cast<int>(std::round(v)) & 0xFF;
    };
    return ch(0) | (ch(8) << 8) | (ch(16) << 16);
}

int hsvColour(int h, int s, int v) {
    double hh = h * 360.0 / 255.0, ss = s / 255.0, vv = v / 255.0;
    double chroma = vv * ss, hp = std::fmod(hh / 60.0, 6.0);
    double x = chroma * (1 - std::abs(std::fmod(hp, 2.0) - 1)), m = vv - chroma;
    double r = 0, g = 0, b = 0;
    switch (static_cast<int>(std::floor(hp))) {
    case 0: r = chroma; g = x; break;
    case 1: r = x; g = chroma; break;
    case 2: g = chroma; b = x; break;
    case 3: g = x; b = chroma; break;
    case 4: r = x; b = chroma; break;
    case 5: r = chroma; b = x; break;
    default: break;
    }
    auto ch = [&](double c) { return static_cast<int>(std::round((c + m) * 255)); };
    return ch(r) | (ch(g) << 8) | (ch(b) << 16);
}

// Triangle wave in [-1, 1] with the given period, as GM8 uses for every wiggle.
double triangle(int t, int period) {
    double f = static_cast<double>(t % period) / (period / 4.0);
    if (f > 2) f = 4 - f;
    return f - 1;
}

enum EffectSlot { kRingFx, kEllipseFx, kFireworkFx, kSmokeFx, kSmokeUpFx, kStarFx, kSparkFx, kFlareFx, kCloudFx };

} // namespace

Particles::Particles(Game& g) : game_(g) {
    for (int s = 0; s <= 13; ++s) shapes_.push_back(makeShape(s));
}

double Particles::next(double bound) { return game_.randomUnit() * bound; }

int Particles::nextInt(int bound) {
    uint64_t r = game_.nextRandom();
    return static_cast<int>((r * (static_cast<uint64_t>(static_cast<uint32_t>(bound)) + 1)) >> 32);
}

double Particles::range(double lo, double hi) { return lo < hi ? lo + next(hi - lo) : lo; }

double Particles::distributed(int distribution, double lo, double hi) {
    if (!(lo < hi)) return lo;
    if (distribution == 0) return lo + next(hi - lo);
    double x;
    do {
        x = next(6) - 3;
    } while (!(std::exp(-x * x * 0.5) > next(1)));
    if (distribution == 1) return lo + (hi - lo) * (x + 3) / 6;
    if (x < 0) x += 6;
    return lo + (hi - lo) * x / 6;
}

const Frame& Particles::shapeFrame(int shape) {
    if (shape < 0 || shape >= static_cast<int>(shapes_.size())) shape = 0;
    return shapes_[static_cast<size_t>(shape)];
}

int Particles::createType() {
    for (size_t i = 0; i < types.size(); ++i)
        if (!types[i].alive) {
            types[i] = PartType();
            return static_cast<int>(i);
        }
    types.emplace_back();
    return static_cast<int>(types.size() - 1);
}

int Particles::createSystem() {
    for (size_t i = 0; i < systems.size(); ++i)
        if (!systems[i].alive) {
            systems[i] = PartSystem();
            return static_cast<int>(i);
        }
    systems.emplace_back();
    return static_cast<int>(systems.size() - 1);
}

// One particle, drawing its random values in GM8's order: speed, direction, angle, life,
// colour (even when a colour is given), size, subimage and the wiggle phase.
bool Particles::spawn(std::vector<Particle>& out, int typeIndex, double x, double y, int colour) {
    PartType* t = type(typeIndex);
    if (!t) return false;
    Particle p;
    p.type = typeIndex;
    p.x = x;
    p.y = y;
    p.speed = range(t->speedMin, t->speedMax);
    p.dir = range(t->dirMin, t->dirMax);
    p.angle = range(t->angMin, t->angMax);
    p.lifetime = static_cast<int>(std::round(range(t->lifeMin, t->lifeMax)));
    int own = t->c1;
    if (t->colourMode == 3) {
        own = lerpColour(t->c1, t->c2, next(1));
    } else if (t->colourMode == 4 || t->colourMode == 5) {
        int v[3];
        for (int k = 0; k < 3; ++k) v[k] = static_cast<int>(std::round(range(t->range[2 * k], t->range[2 * k + 1])));
        own = t->colourMode == 4 ? (v[0] | (v[1] << 8) | (v[2] << 16)) : hsvColour(v[0], v[1], v[2]);
    }
    p.colour = colour >= 0 ? colour : own;
    p.alpha = t->alpha1;
    p.size = range(t->sizeMin, t->sizeMax);
    if (t->useSprite && t->spriteRandom) p.subimage = nextInt(10000);
    p.randomStart = nextInt(100000);
    out.push_back(p);
    return true;
}

void Particles::spawnMany(std::vector<Particle>& out, int typeIndex, double x, double y, int number, int colour) {
    for (int k = 0; k < number; ++k) spawn(out, typeIndex, x, y, colour);
}

void Particles::create(int system, double x, double y, int typeIndex, int number, int colour) {
    if (PartSystem* s = this->system(system)) spawnMany(s->parts, typeIndex, x, y, number, colour);
}

void Particles::emit(PartSystem& s, const Emitter& e, int typeIndex, int number) {
    if (number < 0) {
        if (nextInt(-number) != 0) return;
        number = 1;
    }
    for (int k = 0; k < number; ++k) {
        double u, v;
        while (true) {
            u = distributed(e.distribution, 0, 1);
            v = distributed(e.distribution, 0, 1);
            if (e.distribution == 2 && e.shape != 3) {
                if (next(1) >= 0.5) v = next(1);
                else u = next(1);
            }
            double dx = u * 2 - 1, dy = v * 2 - 1;
            if (e.shape == 1 && std::hypot(dx, dy) > 1) continue;
            // GM8's diamond test has no absolute values: it only rejects the lower-right corner.
            // Kept as is, since it also decides how many random numbers a burst consumes.
            if (e.shape == 2 && dx + dy > 1) continue;
            if (e.shape == 3) v = u;
            break;
        }
        spawn(s.parts, typeIndex, e.xmin + (e.xmax - e.xmin) * u, e.ymin + (e.ymax - e.ymin) * v, -1);
    }
}

void Particles::burst(int system, int emitter, int typeIndex, int number) {
    PartSystem* s = this->system(system);
    if (!s || emitter < 0 || emitter >= static_cast<int>(s->emitters.size()) || !s->emitters[emitter].alive) return;
    emit(*s, s->emitters[emitter], typeIndex, number);
}

void Particles::updateSystem(PartSystem& s) {
    // Ages first: a particle that reaches its life spawns its death particles, the others
    // their step particles; the dead are removed before anything moves.
    size_t count = s.parts.size();
    for (size_t k = 0; k < count; ++k) {
        Particle& p = s.parts[k];
        p.timer += 1;
        const PartType* t = type(p.type);
        if (!t) continue;
        bool dead = p.timer >= p.lifetime;
        int number = dead ? t->deathNumber : t->stepNumber, spawnType = dead ? t->deathType : t->stepType;
        if (number < 0 && nextInt(-number) == 0) number = 1;
        double x = p.x, y = p.y;
        spawnMany(s.parts, spawnType, x, y, number, -1);  // may reallocate: p is not used below
    }
    s.parts.erase(std::remove_if(s.parts.begin(), s.parts.end(), [](const Particle& p) { return p.timer >= p.lifetime; }),
                  s.parts.end());
    for (Particle& p : s.parts) {
        const PartType* t = type(p.type);
        if (!t) continue;
        p.speed = std::max(0.0, p.speed + t->speedIncr);
        p.dir += t->dirIncr;
        p.angle += t->angIncr;
        if (t->gravity != 0) {
            double hs = std::cos(p.dir * kPi / 180) * p.speed + std::cos(t->gravityDir * kPi / 180) * t->gravity;
            double vs = -std::sin(p.dir * kPi / 180) * p.speed - std::sin(t->gravityDir * kPi / 180) * t->gravity;
            p.speed = std::sqrt(hs * hs + vs * vs);
            p.dir = -std::atan2(vs, hs) * 180 / kPi;
        }
        double dir = p.dir + t->dirWiggle * triangle(p.timer + p.randomStart * 3, 24);
        double speed = p.speed + t->speedWiggle * triangle(p.timer + p.randomStart * 4, 20);
        p.x += std::cos(dir * kPi / 180) * speed;
        p.y -= std::sin(dir * kPi / 180) * speed;
        // Size, then colour and alpha over the two halves of the particle's life.
        p.size = std::max(0.0, p.size + t->sizeIncr);
        double half = p.lifetime >= 1 ? p.timer * 2.0 / p.lifetime : 1;
        if (t->colourMode == 1) p.colour = lerpColour(t->c1, t->c2, half / 2);
        else if (t->colourMode == 2) p.colour = half < 1 ? lerpColour(t->c1, t->c2, half) : lerpColour(t->c2, t->c3, half - 1);
        p.alpha = half >= 1 ? (half - 1) * t->alpha3 + (2 - half) * t->alpha2 : half * t->alpha2 + (1 - half) * t->alpha1;
    }
    for (const Emitter& e : s.emitters)
        if (e.alive && e.streamNumber != 0) emit(s, e, e.streamType, e.streamNumber);
}

void Particles::update() {
    for (size_t k = 0; k < systems.size(); ++k)
        if (systems[k].alive && systems[k].autoUpdate) updateSystem(systems[k]);
}

void Particles::drawSystem(Renderer& r, const PartSystem& s) {
    if (!s.alive || !s.autoDraw) return;
    BlendFactor bs = r.blendSrc, bd = r.blendDst;
    size_t n = s.parts.size();
    for (size_t k = 0; k < n; ++k) {
        const Particle& p = s.parts[s.oldToNew ? k : n - 1 - k];
        PartType* t = type(p.type);
        if (!t) continue;
        double angle = p.angle + t->angWiggle * triangle(p.timer + p.randomStart * 2, 16) + (t->angRelative ? p.dir : 0);
        double size = p.size + t->sizeWiggle * triangle(p.timer + p.randomStart, 16);
        if (t->additive) r.setBlendMode(1);
        if (t->useSprite) {
            Sprite* sp = game_.sprite(t->sprite);
            if (sp && !sp->frames.empty()) {
                int count = static_cast<int>(sp->frames.size());
                int f = p.subimage;
                if (t->spriteAnimate) f += t->spriteStretch && p.lifetime > 0 ? count * p.timer / p.lifetime : p.timer;
                f = ((f % count) + count) % count;
                const Frame& fr = sp->frames[static_cast<size_t>(f)];
                r.drawImage(fr, 0, 0, fr.width, fr.height, p.x + s.ox, p.y + s.oy, sp->xorigin, sp->yorigin,
                            size * t->xscale, size * t->yscale, angle, p.colour, p.alpha);
            }
        } else {
            const Frame& fr = shapeFrame(t->shape);
            r.drawImage(fr, 0, 0, fr.width, fr.height, p.x + s.ox, p.y + s.oy, 32, 32, size * t->xscale,
                        size * t->yscale, angle, p.colour, p.alpha);
        }
        r.blendSrc = bs;
        r.blendDst = bd;
    }
}

// effect_create_above/below. Sizes: 0 small, 2 large, anything else medium. Speeds, growth and
// lives are tuned for 30 steps per second and scaled for faster rooms, as GM8 does.
void Particles::effect(int kind, double x, double y, int size, int colour, bool above) {
    if (kind < 0 || kind > 11) return;
    if (!effectsReady_) {
        effectsReady_ = true;
        effectBelow_ = createSystem();
        effectAbove_ = createSystem();
        for (int& t : explosionTypes_) t = createType();
        for (auto& kindTypes : effectTypes_)
            for (int& t : kindTypes) t = createType();
        rainType_ = createType();
        snowType_ = createType();
        systems[effectBelow_].depth = 100000;
        systems[effectAbove_].depth = -100000;
    }
    int sys = above ? effectAbove_ : effectBelow_;
    if (!system(sys)) return;
    int sz = size == 0 ? 0 : (size == 2 ? 2 : 1);
    double speed = game_.room().speed > 0 ? game_.room().speed : 30;
    double fps = std::max(30.0 / speed, 1.0);
    auto life = [&](double steps) { return static_cast<int>(std::round(steps / fps)); };
    auto typeAt = [&](int id) -> PartType& { return types[static_cast<size_t>(id)]; };
    auto fixed = [](PartType& t) {  // the fields every point-like effect resets
        t.sizeWiggle = 0;
        t.angMin = 0;
        t.angMax = 360;
        t.angIncr = 0;
        t.angWiggle = 0;
        t.angRelative = false;
    };
    switch (kind) {
    case 0: {  // ef_explosion: 20 coloured puffs flying out, one dark puff growing in place
        static const double sizes[3] = {0.1, 0.3, 0.4}, grow[3] = {0.05, 0.1, 0.2}, speeds[3] = {2, 4, 7},
                            slow[3] = {-0.1, -0.18, -0.2}, lifeLo[3] = {10, 12, 15}, lifeHi[3] = {15, 17, 20},
                            darkGrow[3] = {0.1, 0.2, 0.4}, darkLife[3] = {15, 17, 20};
        for (int pass = 0; pass < 2; ++pass) {
            PartType& t = typeAt(explosionTypes_[sz * 2 + pass]);
            t.useSprite = false;
            t.shape = 10;
            fixed(t);
            t.dirMin = 0;
            t.dirMax = 360;
            t.dirIncr = 0;
            t.dirWiggle = 0;
            t.speedWiggle = 0;
            t.sizeMin = t.sizeMax = sizes[sz];
            if (pass == 0) {
                t.alpha1 = 0.6, t.alpha2 = 0.3, t.alpha3 = 0;
                t.sizeIncr = fps * grow[sz];
                t.speedMin = t.speedMax = fps * speeds[sz];
                t.speedIncr = fps * slow[sz];
                t.lifeMin = life(lifeLo[sz]);
                t.lifeMax = life(lifeHi[sz]);
            } else {
                t.alpha1 = 0.8, t.alpha2 = 0.4, t.alpha3 = 0;
                t.sizeIncr = fps * darkGrow[sz];
                t.lifeMin = t.lifeMax = life(darkLife[sz]);
            }
        }
        create(sys, x, y, explosionTypes_[sz * 2], 20, colour);
        create(sys, x, y, explosionTypes_[sz * 2 + 1], 1, 0);
        break;
    }
    case 1:    // ef_ring
    case 2: {  // ef_ellipse: a ring that grows from nothing (flattened for the ellipse)
        bool ellipse = kind == 2;
        static const double ringGrow[3] = {0.15, 0.25, 0.4}, ellipseGrow[3] = {0.2, 0.35, 0.6};
        static const double lo[3] = {10, 13, 18}, hi[3] = {12, 15, 20};
        PartType& t = typeAt(effectTypes_[ellipse ? kEllipseFx : kRingFx][sz]);
        t.useSprite = false;
        t.shape = 6;
        t.alpha1 = 1, t.alpha2 = 0.5, t.alpha3 = 0;
        t.sizeMin = t.sizeMax = 0;
        t.sizeWiggle = 0;
        if (ellipse) t.xscale = 1, t.yscale = 0.5;
        t.sizeIncr = fps * (ellipse ? ellipseGrow[sz] : ringGrow[sz]);
        t.lifeMin = life(lo[sz]);
        t.lifeMax = life(hi[sz]);
        create(sys, x, y, effectTypes_[ellipse ? kEllipseFx : kRingFx][sz], 1, colour);
        break;
    }
    case 3: {  // ef_firework: flares thrown in every direction, pulled down by gravity
        static const double top[3] = {3, 6, 8}, lo[3] = {15, 20, 30}, hi[3] = {25, 30, 40}, grav[3] = {0.1, 0.15, 0.17};
        static const int count[3] = {75, 150, 250};
        PartType& t = typeAt(effectTypes_[kFireworkFx][sz]);
        t.useSprite = false;
        t.shape = 8;
        t.sizeMin = 0.1, t.sizeMax = 0.2, t.sizeIncr = 0, t.sizeWiggle = 0;
        t.speedMin = fps * 0.5, t.speedMax = fps * top[sz], t.speedIncr = 0, t.speedWiggle = 0;
        t.dirMin = 0, t.dirMax = 360, t.dirIncr = 0, t.dirWiggle = 0;
        t.alpha1 = 1, t.alpha2 = 0.7, t.alpha3 = 0.4;
        t.gravityDir = 270;
        t.gravity = grav[sz];
        t.lifeMin = life(lo[sz]);
        t.lifeMax = life(hi[sz]);
        create(sys, x, y, effectTypes_[kFireworkFx][sz], count[sz], colour);
        break;
    }
    case 4:    // ef_smoke
    case 5: {  // ef_smokeup: puffs scattered around the point (rising for smoke up)
        bool up = kind == 5;
        static const double lo[3] = {0.2, 0.4, 0.4}, hi[3] = {0.4, 0.7, 1}, lifeSteps[3] = {25, 30, 50};
        static const double upLo[3] = {3, 5, 6}, upHi[3] = {4, 6, 7};
        static const int count[3] = {6, 11, 16}, spread[3] = {9, 29, 59}, shift[3] = {5, 15, 30};
        int id = effectTypes_[up ? kSmokeUpFx : kSmokeFx][sz];
        PartType& t = typeAt(id);
        t.useSprite = false;
        t.shape = 10;
        t.sizeIncr = fps * -0.01;
        t.sizeWiggle = 0;
        t.alpha1 = 0.4, t.alpha2 = 0.2, t.alpha3 = 0;
        if (up) {
            t.speedIncr = 0, t.speedWiggle = 0;
            t.dirMin = t.dirMax = 90, t.dirIncr = 0, t.dirWiggle = 0;
            t.speedMin = fps * upLo[sz];
            t.speedMax = fps * upHi[sz];
        }
        t.sizeMin = lo[sz];
        t.sizeMax = hi[sz];
        t.lifeMin = t.lifeMax = life(lifeSteps[sz]);
        for (int k = 0; k < count[sz]; ++k) {
            int dx = nextInt(spread[sz]) - shift[sz];
            int dy = nextInt(spread[sz]) - shift[sz];
            create(sys, x + dx, y + dy, id, 1, colour);
        }
        break;
    }
    case 6:    // ef_star
    case 7:    // ef_spark
    case 8: {  // ef_flare: one shape at a random angle that shrinks away
        static const double sizes[3] = {0.4, 0.75, 1.2}, shrink[3] = {-0.02, -0.03, -0.04}, lifeSteps[3] = {20, 25, 30};
        int slot = kind == 6 ? kStarFx : (kind == 7 ? kSparkFx : kFlareFx);
        PartType& t = typeAt(effectTypes_[slot][sz]);
        t.useSprite = false;
        t.shape = kind == 6 ? 4 : (kind == 7 ? 9 : 8);
        fixed(t);
        t.sizeMin = sizes[sz];
        t.sizeMax = kind == 6 && sz == 0 ? 0.3 : sizes[sz];  // GM8 has min > max for the small star
        // The star's shrink scales with the room speed like the rest; spark and flare divide by it.
        t.sizeIncr = kind == 6 ? fps * shrink[sz] : shrink[sz] / fps;
        t.lifeMin = t.lifeMax = life(lifeSteps[sz]);
        create(sys, x, y, effectTypes_[slot][sz], 1, colour);
        break;
    }
    case 9: {  // ef_cloud: a big flat puff fading in and out
        static const double sizes[3] = {2, 4, 8};
        PartType& t = typeAt(effectTypes_[kCloudFx][sz]);
        t.useSprite = false;
        t.shape = 10;
        t.sizeIncr = 0, t.sizeWiggle = 0;
        t.xscale = 1, t.yscale = 0.5;
        t.alpha1 = 0, t.alpha2 = 0.3, t.alpha3 = 0;
        t.lifeMin = t.lifeMax = life(100);
        t.sizeMin = t.sizeMax = sizes[sz];
        create(sys, x, y, effectTypes_[kCloudFx][sz], 1, colour);
        break;
    }
    case 10: {  // ef_rain: streaks across the whole room, falling from above it
        static const int count[3] = {2, 5, 9};
        PartType& t = typeAt(rainType_);
        t.useSprite = false;
        t.shape = 3;
        t.sizeMin = 0.2, t.sizeMax = 0.3, t.sizeIncr = 0, t.sizeWiggle = 0;
        t.angMin = t.angMax = 0, t.angIncr = 0, t.angWiggle = 0, t.angRelative = true;
        t.speedMin = t.speedMax = fps * 7, t.speedIncr = 0, t.speedWiggle = 0;
        t.dirMin = t.dirMax = 260, t.dirIncr = 0, t.dirWiggle = 0;
        t.alpha1 = t.alpha2 = t.alpha3 = 0.4;
        t.lifeMin = t.lifeMax = static_cast<int>(std::round(0.2 / fps * game_.room().height));
        for (int k = 0; k < count[sz]; ++k) {
            double rx = next(1.2) * game_.room().width;
            double ry = nextInt(19) - 30;
            create(sys, rx, ry, rainType_, 1, colour);
        }
        break;
    }
    case 11: {  // ef_snow
        static const int count[3] = {1, 3, 7};
        PartType& t = typeAt(snowType_);
        t.useSprite = false;
        t.shape = 13;
        t.sizeMin = 0.1, t.sizeMax = 0.25, t.sizeIncr = 0, t.sizeWiggle = 0;
        t.alpha1 = t.alpha2 = t.alpha3 = 0.6;
        fixed(t);
        t.speedMin = fps * 2.5, t.speedMax = fps * 3, t.speedIncr = 0, t.speedWiggle = 0;
        t.dirMin = 240, t.dirMax = 300, t.dirIncr = 0, t.dirWiggle = 20;
        t.lifeMin = t.lifeMax = static_cast<int>(std::round(0.5 / fps * game_.room().height));
        for (int k = 0; k < count[sz]; ++k) {
            double rx = next(1.2) * game_.room().width - 60;
            double ry = nextInt(19) - 30;
            create(sys, rx, ry, snowType_, 1, colour);
        }
        break;
    }
    }
}

void Particles::clearEffects() {
    if (PartSystem* s = system(effectAbove_)) s->parts.clear();
    if (PartSystem* s = system(effectBelow_)) s->parts.clear();
}

} // namespace gm8
