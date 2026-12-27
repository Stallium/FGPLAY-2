// FGplay GameMaker 8 runtime — particle systems and built-in effects.
#pragma once

#include <vector>

#include "GMData.h"

namespace gm8 {

class Game;
class Renderer;

struct PartType {
    bool alive = true;
    int shape = 0;
    bool useSprite = false;
    int sprite = -1;
    bool spriteAnimate = true, spriteStretch = false, spriteRandom = false;
    double sizeMin = 1, sizeMax = 1, sizeIncr = 0, sizeWiggle = 0;
    double xscale = 1, yscale = 1;
    double angMin = 0, angMax = 0, angIncr = 0, angWiggle = 0;
    bool angRelative = false;
    int colourMode = 0;  // 0 one, 1 two, 2 three, 3 mix, 4 rgb, 5 hsv
    int c1 = 0xFFFFFF, c2 = 0xFFFFFF, c3 = 0xFFFFFF;
    int range[6] = {0, 0, 0, 0, 0, 0};  // rgb or hsv: min/max pairs
    double alpha1 = 1, alpha2 = 1, alpha3 = 1;
    bool additive = false;
    int lifeMin = 100, lifeMax = 100;
    double speedMin = 0, speedMax = 0, speedIncr = 0, speedWiggle = 0;
    double dirMin = 0, dirMax = 0, dirIncr = 0, dirWiggle = 0;
    double gravity = 0, gravityDir = 270;
    int stepType = 0, stepNumber = 0, deathType = 0, deathNumber = 0;
};

struct Particle {
    int type = 0;
    int timer = 0, lifetime = 0;
    double x = 0, y = 0, speed = 0, dir = 0, angle = 0, size = 1, alpha = 1;
    int colour = 0xFFFFFF;
    int subimage = 0, randomStart = 0;
};

struct Emitter {
    bool alive = true;
    double xmin = 0, xmax = 0, ymin = 0, ymax = 0;
    int shape = 0;         // 0 rectangle, 1 ellipse, 2 diamond, 3 line
    int distribution = 0;  // 0 linear, 1 gaussian, 2 inverse gaussian
    int streamType = 0, streamNumber = 0;
};

struct PartSystem {
    bool alive = true;
    double depth = 0;
    double ox = 0, oy = 0;
    bool autoUpdate = true, autoDraw = true, oldToNew = true;
    std::vector<Particle> parts;
    std::vector<Emitter> emitters;
};

// Follows GameMaker 8: every random value comes from the game's own generator, in the order
// the original runner draws them, so particles never change what random() returns later.
class Particles {
public:
    explicit Particles(Game& g);
    std::vector<PartType> types;
    std::vector<PartSystem> systems;

    int createType();
    int createSystem();
    // colour < 0 keeps the type's colour.
    void create(int system, double x, double y, int type, int number, int colour = -1);
    void burst(int system, int emitter, int type, int number);
    void update();
    void updateSystem(PartSystem& s);
    void drawSystem(Renderer& r, const PartSystem& s);
    void effect(int kind, double x, double y, int size, int colour, bool above);
    void clearEffects();
    const Frame& shapeImage(int shape) { return shapeFrame(shape); }  // pt_shape_* image (64×64)
    PartType* type(int i) { return i >= 0 && i < static_cast<int>(types.size()) && types[i].alive ? &types[i] : nullptr; }
    PartSystem* system(int i) { return i >= 0 && i < static_cast<int>(systems.size()) && systems[i].alive ? &systems[i] : nullptr; }

private:
    double next(double bound);
    int nextInt(int bound);  // [0, bound]
    double range(double lo, double hi);
    double distributed(int distribution, double lo, double hi);
    bool spawn(std::vector<Particle>& out, int typeIndex, double x, double y, int colour);
    void spawnMany(std::vector<Particle>& out, int typeIndex, double x, double y, int number, int colour);
    void emit(PartSystem& s, const Emitter& e, int typeIndex, int number);
    const Frame& shapeFrame(int shape);

    Game& game_;
    std::vector<Frame> shapes_;
    // Built-in effects: two systems and one type per effect and size, made on first use.
    bool effectsReady_ = false;
    int effectBelow_ = -1, effectAbove_ = -1;
    int explosionTypes_[6] = {};
    int effectTypes_[9][3] = {};  // ring, ellipse, firework, smoke, smoke up, star, spark, flare, cloud
    int rainType_ = -1, snowType_ = -1;
};

} // namespace gm8
