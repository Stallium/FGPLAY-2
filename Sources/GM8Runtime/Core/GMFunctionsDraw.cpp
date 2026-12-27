// FGplay GameMaker 8 runtime — drawing, sprites, backgrounds, tiles, particles.
#include <algorithm>
#include <cmath>
#include <cstdio>

#include "GMFunctionsCommon.h"
#include "GMRuntime.h"

namespace gm8 {

namespace {

// subimg < 0 means "the calling instance's image_index" in GameMaker 8.
const Frame* spriteFrame(Game& g, Ctx& c, int spr, double sub, Sprite** out = nullptr) {
    Sprite* s = g.sprite(spr);
    if (out) *out = s;
    if (!s || s->frames.empty()) return nullptr;
    int count = static_cast<int>(s->frames.size());
    if (sub < 0) sub = c.self ? c.self->imageIndex : 0;
    int f = static_cast<int>(std::floor(sub)) % count;
    if (f < 0) f += count;
    return &s->frames[static_cast<size_t>(f)];
}

Renderer& rd(Game& g) { return g.renderer(); }

// ---------------------------------------------------------------- sprites
FN(draw_sprite) {
    Sprite* s;
    const Frame* f = spriteFrame(g, c, I(0), R(1), &s);
    if (!f) return Value(0.0);
    rd(g).drawImage(*f, 0, 0, f->width, f->height, R(2), R(3), s->xorigin, s->yorigin, 1, 1, 0, 0xFFFFFF, rd(g).alpha);
    return Value(0.0);
}
FN(draw_sprite_ext) {
    Sprite* s;
    const Frame* f = spriteFrame(g, c, I(0), R(1), &s);
    if (!f) return Value(0.0);
    rd(g).drawImage(*f, 0, 0, f->width, f->height, R(2), R(3), s->xorigin, s->yorigin, R(4), R(5), R(6), I(7), R(8));
    return Value(0.0);
}
FN(draw_sprite_part) {
    const Frame* f = spriteFrame(g, c, I(0), R(1));
    if (!f) return Value(0.0);
    rd(g).drawImage(*f, I(2), I(3), I(4), I(5), R(6), R(7), 0, 0, 1, 1, 0, 0xFFFFFF, rd(g).alpha);
    return Value(0.0);
}
FN(draw_sprite_part_ext) {
    const Frame* f = spriteFrame(g, c, I(0), R(1));
    if (!f) return Value(0.0);
    rd(g).drawImage(*f, I(2), I(3), I(4), I(5), R(6), R(7), 0, 0, R(8), R(9), 0, I(10), R(11));
    return Value(0.0);
}
FN(draw_sprite_stretched) {
    const Frame* f = spriteFrame(g, c, I(0), R(1));
    if (!f || f->width == 0 || f->height == 0) return Value(0.0);
    rd(g).drawImage(*f, 0, 0, f->width, f->height, R(2), R(3), 0, 0, R(4) / f->width, R(5) / f->height, 0, 0xFFFFFF, rd(g).alpha);
    return Value(0.0);
}
FN(draw_sprite_stretched_ext) {
    const Frame* f = spriteFrame(g, c, I(0), R(1));
    if (!f || f->width == 0 || f->height == 0) return Value(0.0);
    rd(g).drawImage(*f, 0, 0, f->width, f->height, R(2), R(3), 0, 0, R(4) / f->width, R(5) / f->height, 0, I(6), R(7));
    return Value(0.0);
}
FN(draw_sprite_tiled) {
    Sprite* s;
    const Frame* f = spriteFrame(g, c, I(0), R(1), &s);
    if (!f) return Value(0.0);
    rd(g).drawTiled(*f, R(2) - s->xorigin, R(3) - s->yorigin, 1, 1, true, true, 0xFFFFFF, rd(g).alpha);
    return Value(0.0);
}
FN(draw_sprite_general) {
    const Frame* f = spriteFrame(g, c, I(0), R(1));
    if (!f) return Value(0.0);
    rd(g).drawImageColoured(*f, I(2), I(3), I(4), I(5), R(6), R(7), 0, 0, R(8), R(9), R(10), I(11), I(12), I(13), I(14), R(15));
    return Value(0.0);
}

// ---------------------------------------------------------------- backgrounds
const Frame* bgFrame(Game& g, int index) {
    Background* b = g.background(index);
    return (b && !b->image.pixels.empty()) ? &b->image : nullptr;
}
FN(draw_background) {
    const Frame* f = bgFrame(g, I(0));
    if (f) rd(g).drawImage(*f, 0, 0, f->width, f->height, R(1), R(2), 0, 0, 1, 1, 0, 0xFFFFFF, rd(g).alpha);
    return Value(0.0);
}
FN(draw_background_ext) {
    const Frame* f = bgFrame(g, I(0));
    if (f) rd(g).drawImage(*f, 0, 0, f->width, f->height, R(1), R(2), 0, 0, R(3), R(4), R(5), I(6), R(7));
    return Value(0.0);
}
FN(draw_background_stretched) {
    const Frame* f = bgFrame(g, I(0));
    if (f) rd(g).drawImage(*f, 0, 0, f->width, f->height, R(1), R(2), 0, 0, R(3) / f->width, R(4) / f->height, 0, 0xFFFFFF, rd(g).alpha);
    return Value(0.0);
}
FN(draw_background_stretched_ext) {
    const Frame* f = bgFrame(g, I(0));
    if (f) rd(g).drawImage(*f, 0, 0, f->width, f->height, R(1), R(2), 0, 0, R(3) / f->width, R(4) / f->height, 0, I(5), R(6));
    return Value(0.0);
}
FN(draw_background_tiled) {
    const Frame* f = bgFrame(g, I(0));
    if (f) rd(g).drawTiled(*f, R(1), R(2), 1, 1, true, true, 0xFFFFFF, rd(g).alpha);
    return Value(0.0);
}
FN(draw_background_part) {
    const Frame* f = bgFrame(g, I(0));
    if (f) rd(g).drawImage(*f, I(1), I(2), I(3), I(4), R(5), R(6), 0, 0, 1, 1, 0, 0xFFFFFF, rd(g).alpha);
    return Value(0.0);
}
FN(draw_background_part_ext) {
    const Frame* f = bgFrame(g, I(0));
    if (f) rd(g).drawImage(*f, I(1), I(2), I(3), I(4), R(5), R(6), 0, 0, R(7), R(8), 0, I(9), R(10));
    return Value(0.0);
}

// ---------------------------------------------------------------- text
std::string textArg(const Value& v) { return v.isString() ? v.str() : realToString(v.real()); }
const Font* curFont(Game& g) { return g.fontAsset(rd(g).font); }
FN(draw_text) {
    int col = rd(g).colour;
    rd(g).drawText(curFont(g), R(0), R(1), textArg(a[2]), -1, -1, 1, 1, 0, col, col, col, col, rd(g).alpha);
    return Value(0.0);
}
FN(draw_text_ext) {
    int col = rd(g).colour;
    rd(g).drawText(curFont(g), R(0), R(1), textArg(a[2]), R(3), R(4), 1, 1, 0, col, col, col, col, rd(g).alpha);
    return Value(0.0);
}
FN(draw_text_color) {
    rd(g).drawText(curFont(g), R(0), R(1), textArg(a[2]), -1, -1, 1, 1, 0, I(3), I(4), I(5), I(6), R(7));
    return Value(0.0);
}
FN(draw_text_ext_color) {
    rd(g).drawText(curFont(g), R(0), R(1), textArg(a[2]), R(3), R(4), 1, 1, 0, I(5), I(6), I(7), I(8), R(9));
    return Value(0.0);
}
FN(draw_text_transformed) {
    int col = rd(g).colour;
    rd(g).drawText(curFont(g), R(0), R(1), textArg(a[2]), -1, -1, R(3), R(4), R(5), col, col, col, col, rd(g).alpha);
    return Value(0.0);
}
FN(draw_text_ext_transformed) {
    int col = rd(g).colour;
    rd(g).drawText(curFont(g), R(0), R(1), textArg(a[2]), R(3), R(4), R(5), R(6), R(7), col, col, col, col, rd(g).alpha);
    return Value(0.0);
}
FN(draw_text_transformed_color) {
    rd(g).drawText(curFont(g), R(0), R(1), textArg(a[2]), -1, -1, R(3), R(4), R(5), I(6), I(7), I(8), I(9), R(10));
    return Value(0.0);
}
FN(draw_text_ext_transformed_color) {
    rd(g).drawText(curFont(g), R(0), R(1), textArg(a[2]), R(3), R(4), R(5), R(6), R(7), I(8), I(9), I(10), I(11), R(12));
    return Value(0.0);
}
FN(string_width) { int w, h; Renderer::textSize(curFont(g), textArg(a[0]), -1, -1, w, h); return Value(w); }
FN(string_height) { int w, h; Renderer::textSize(curFont(g), textArg(a[0]), -1, -1, w, h); return Value(h); }
FN(string_width_ext) { int w, h; Renderer::textSize(curFont(g), textArg(a[0]), R(1), R(2), w, h); return Value(w); }
FN(string_height_ext) { int w, h; Renderer::textSize(curFont(g), textArg(a[0]), R(1), R(2), w, h); return Value(h); }

// ---------------------------------------------------------------- state
FN(draw_set_color) { rd(g).colour = I(0); return Value(0.0); }
FN(draw_get_color) { return Value(rd(g).colour); }
FN(draw_set_alpha) { rd(g).alpha = R(0); return Value(0.0); }
FN(draw_get_alpha) { return Value(rd(g).alpha); }
FN(draw_set_font) { rd(g).font = I(0); return Value(0.0); }
FN(draw_set_halign) { rd(g).halign = I(0); return Value(0.0); }
FN(draw_set_valign) { rd(g).valign = I(0); return Value(0.0); }
FN(draw_set_blend_mode) { rd(g).setBlendMode(I(0)); return Value(0.0); }
FN(draw_set_blend_mode_ext) { rd(g).setBlendModeExt(I(0), I(1)); return Value(0.0); }
FN(d3d_set_fog) { rd(g).fog = a[0].truthy(); rd(g).fogColour = I(1); return Value(0.0); }

// ---------------------------------------------------------------- primitives
FN(draw_rectangle) { int col = rd(g).colour; rd(g).drawRect(R(0), R(1), R(2), R(3), col, col, col, col, rd(g).alpha, a[4].truthy()); return Value(0.0); }
FN(draw_rectangle_color) { rd(g).drawRect(R(0), R(1), R(2), R(3), I(4), I(5), I(6), I(7), rd(g).alpha, a[8].truthy()); return Value(0.0); }
FN(draw_roundrect) { int col = rd(g).colour; rd(g).drawRect(R(0), R(1), R(2), R(3), col, col, col, col, rd(g).alpha, a[4].truthy()); return Value(0.0); }
FN(draw_ellipse) { int col = rd(g).colour; rd(g).drawEllipse(R(0), R(1), R(2), R(3), col, col, rd(g).alpha, a[4].truthy()); return Value(0.0); }
FN(draw_ellipse_color) { rd(g).drawEllipse(R(0), R(1), R(2), R(3), I(4), I(5), rd(g).alpha, a[6].truthy()); return Value(0.0); }
FN(draw_circle) { int col = rd(g).colour; rd(g).drawEllipse(R(0) - R(2), R(1) - R(2), R(0) + R(2), R(1) + R(2), col, col, rd(g).alpha, a[3].truthy()); return Value(0.0); }
FN(draw_circle_color) { rd(g).drawEllipse(R(0) - R(2), R(1) - R(2), R(0) + R(2), R(1) + R(2), I(3), I(4), rd(g).alpha, a[5].truthy()); return Value(0.0); }
FN(draw_line) { int col = rd(g).colour; rd(g).drawLine(R(0), R(1), R(2), R(3), 1, col, col, rd(g).alpha); return Value(0.0); }
FN(draw_line_width) { int col = rd(g).colour; rd(g).drawLine(R(0), R(1), R(2), R(3), R(4), col, col, rd(g).alpha); return Value(0.0); }
FN(draw_line_color) { rd(g).drawLine(R(0), R(1), R(2), R(3), 1, I(4), I(5), rd(g).alpha); return Value(0.0); }
FN(draw_line_width_color) { rd(g).drawLine(R(0), R(1), R(2), R(3), R(4), I(5), I(6), rd(g).alpha); return Value(0.0); }
FN(draw_point) { rd(g).drawPoint(R(0), R(1), rd(g).colour, rd(g).alpha); return Value(0.0); }
FN(draw_point_color) { rd(g).drawPoint(R(0), R(1), I(2), rd(g).alpha); return Value(0.0); }
FN(draw_triangle) { int col = rd(g).colour; rd(g).drawTriangle(R(0), R(1), R(2), R(3), R(4), R(5), col, col, col, rd(g).alpha, a[6].truthy()); return Value(0.0); }
FN(draw_triangle_color) { rd(g).drawTriangle(R(0), R(1), R(2), R(3), R(4), R(5), I(6), I(7), I(8), rd(g).alpha, a[9].truthy()); return Value(0.0); }
FN(draw_clear) { rd(g).clearRect(I(0)); return Value(0.0); }
FN(draw_clear_alpha) { rd(g).clearRect(I(0)); return Value(0.0); }
FN(draw_getpixel) {
    Framebuffer& fb = rd(g).fb();
    int x = I(0), y = I(1);
    if (x < 0 || y < 0 || x >= fb.width || y >= fb.height) return Value(0.0);
    uint32_t p = fb.px[static_cast<size_t>(y) * fb.width + x];
    return Value(static_cast<int>(((p >> 16) & 0xFF) | (((p >> 8) & 0xFF) << 8) | ((p & 0xFF) << 16)));
}
FN(draw_healthbar) {
    double amount = std::max(0.0, std::min(100.0, R(4))) / 100.0;
    int back = I(5), mn = I(6), mx = I(7);
    double x1 = R(0), y1 = R(1), x2 = R(2), y2 = R(3);
    if (a[10].truthy()) rd(g).drawRect(x1, y1, x2, y2, back, back, back, back, rd(g).alpha, false);
    int col = static_cast<int>(((mn & 0xFF) + ((mx & 0xFF) - (mn & 0xFF)) * amount)) |
              (static_cast<int>((((mn >> 8) & 0xFF) + (((mx >> 8) & 0xFF) - ((mn >> 8) & 0xFF)) * amount)) << 8) |
              (static_cast<int>((((mn >> 16) & 0xFF) + (((mx >> 16) & 0xFF) - ((mn >> 16) & 0xFF)) * amount)) << 16);
    int dir = I(8);
    double fx1 = x1, fy1 = y1, fx2 = x2, fy2 = y2;
    if (dir == 0) fx2 = x1 + (x2 - x1) * amount;
    else if (dir == 1) fx1 = x2 - (x2 - x1) * amount;
    else if (dir == 2) fy2 = y1 + (y2 - y1) * amount;
    else fy1 = y2 - (y2 - y1) * amount;
    if (amount > 0) rd(g).drawRect(fx1, fy1, fx2, fy2, col, col, col, col, rd(g).alpha, false);
    if (a[11].truthy()) rd(g).drawRect(x1, y1, x2, y2, 0, 0, 0, 0, rd(g).alpha, true);
    return Value(0.0);
}

// ---------------------------------------------------------------- screen
FN(screen_redraw) {
    g.drawScreen();
    g.present();
    g.pumpInputFromLoop(true);
    return Value(0.0);
}
FN(screen_refresh) {
    g.present();
    g.pumpInputFromLoop(true);
    return Value(0.0);
}
FN(screen_save) {
    Framebuffer& fb = rd(g).fb();
    int w = fb.width, h = fb.height, row = (w * 3 + 3) & ~3;
    uint32_t size = 54 + static_cast<uint32_t>(row) * h;
    uint8_t hdr[54] = {'B', 'M'};
    auto put32 = [&](int off, uint32_t v) { for (int k = 0; k < 4; ++k) hdr[off + k] = static_cast<uint8_t>(v >> (8 * k)); };
    put32(2, size);
    put32(10, 54);
    put32(14, 40);
    put32(18, static_cast<uint32_t>(w));
    put32(22, static_cast<uint32_t>(h));
    hdr[26] = 1;
    hdr[28] = 24;
    std::string file(reinterpret_cast<const char*>(hdr), 54);
    file.reserve(size);
    std::vector<uint8_t> line(static_cast<size_t>(row), 0);
    for (int y = h - 1; y >= 0; --y) {
        for (int x = 0; x < w; ++x) {
            uint32_t p = fb.px[static_cast<size_t>(y) * w + x];
            line[static_cast<size_t>(x) * 3] = p & 0xFF;
            line[static_cast<size_t>(x) * 3 + 1] = (p >> 8) & 0xFF;
            line[static_cast<size_t>(x) * 3 + 2] = (p >> 16) & 0xFF;
        }
        file.append(reinterpret_cast<const char*>(line.data()), line.size());
    }
    g.writeFile(S(0), file);
    return Value(0.0);
}

// ---------------------------------------------------------------- sprite resources
FN(sprite_exists) { return Value(g.sprite(I(0)) != nullptr); }
FN(sprite_get_number) { Sprite* s = g.sprite(I(0)); return Value(s ? static_cast<double>(s->frames.size()) : 0.0); }
FN(sprite_get_width) { Sprite* s = g.sprite(I(0)); return Value(s && !s->frames.empty() ? s->frames[0].width : 0); }
FN(sprite_get_height) { Sprite* s = g.sprite(I(0)); return Value(s && !s->frames.empty() ? s->frames[0].height : 0); }
FN(sprite_get_xoffset) { Sprite* s = g.sprite(I(0)); return Value(s ? s->xorigin : 0); }
FN(sprite_get_yoffset) { Sprite* s = g.sprite(I(0)); return Value(s ? s->yorigin : 0); }
FN(sprite_get_name) { Sprite* s = g.sprite(I(0)); return Value(s ? s->name : std::string()); }
FN(sprite_get_bbox_left) { Sprite* s = g.sprite(I(0)); return Value(s && !s->masks.empty() ? s->masks[0].left : 0); }
FN(sprite_get_bbox_right) { Sprite* s = g.sprite(I(0)); return Value(s && !s->masks.empty() ? s->masks[0].right : 0); }
FN(sprite_get_bbox_top) { Sprite* s = g.sprite(I(0)); return Value(s && !s->masks.empty() ? s->masks[0].top : 0); }
FN(sprite_get_bbox_bottom) { Sprite* s = g.sprite(I(0)); return Value(s && !s->masks.empty() ? s->masks[0].bottom : 0); }
FN(sprite_set_offset) { Sprite* s = g.sprite(I(0)); if (s) { s->xorigin = I(1); s->yorigin = I(2); } return Value(0.0); }

// Loads an image file into a sprite (GameMaker's sprite_add rules).
bool loadSpriteImage(Game& g, const std::string& gmPath, int imgnumb, bool removeback, int xorig, int yorig, Sprite& out) {
    std::string path = g.resolvePath(gmPath);
    std::vector<Frame> frames;
    if (!g.platform().decodeImageFile(path, frames) || frames.empty()) {
        g.warnOnce("img:" + gmPath, "no se pudo cargar la imagen " + gmPath);
        return false;
    }
    if (frames.size() == 1 && imgnumb > 1) {
        Frame strip = std::move(frames[0]);
        frames.clear();
        int fw = strip.width / imgnumb;
        for (int k = 0; k < imgnumb && fw > 0; ++k) {
            Frame f;
            f.width = fw;
            f.height = strip.height;
            f.pixels.resize(static_cast<size_t>(fw) * strip.height);
            for (int y = 0; y < strip.height; ++y)
                for (int x = 0; x < fw; ++x)
                    f.pixels[static_cast<size_t>(y) * fw + x] = strip.pixels[static_cast<size_t>(y) * strip.width + k * fw + x];
            frames.push_back(std::move(f));
        }
    }
    if (removeback) {
        for (auto& f : frames) {
            if (f.pixels.empty()) continue;
            uint32_t key = f.pixels[static_cast<size_t>(f.height - 1) * f.width];
            if ((key >> 24) == 0) continue;
            for (auto& p : f.pixels)
                if ((p & 0xFFFFFF) == (key & 0xFFFFFF)) p = 0;
        }
    }
    out.frames = std::move(frames);
    out.xorigin = xorig;
    out.yorigin = yorig;
    buildCollisionMasks(out, false, 0, 0, 0, 0, 0, 0, 0);
    return true;
}

FN(sprite_add) {
    Sprite s;
    s.name = "__newsprite";
    if (!loadSpriteImage(g, S(0), I(1), n > 2 && a[2].truthy(), I(4), I(5), s)) return Value(-1);
    return Value(g.addSprite(std::move(s)));
}
FN(sprite_replace) {
    int index = I(0);
    if (index < 0 || index >= static_cast<int>(g.data().sprites.size())) return Value(0.0);
    Sprite s;
    if (!loadSpriteImage(g, S(1), I(2), n > 3 && a[3].truthy(), I(5), I(6), s)) return Value(0.0);
    s.name = g.data().sprites[index].name;
    s.exists = s.loaded = true;
    g.data().sprites[index] = std::move(s);
    return Value(0.0);
}
FN(sprite_add_sprite) {
    Sprite s;
    std::string err;
    if (!loadGmsprFile(g.resolvePath(S(0)), s, err)) {
        g.warnOnce("gmspr:" + S(0), "no se pudo cargar el sprite " + S(0) + " (" + err + ")");
        return Value(-1);
    }
    s.name = "__newsprite";
    return Value(g.addSprite(std::move(s)));
}
FN(sprite_replace_sprite) {
    int index = I(0);
    if (index < 0 || index >= static_cast<int>(g.data().sprites.size())) return Value(0.0);
    Sprite s;
    std::string err;
    if (!loadGmsprFile(g.resolvePath(S(1)), s, err)) return Value(0.0);
    s.name = g.data().sprites[index].name;
    g.data().sprites[index] = std::move(s);
    return Value(0.0);
}
FN(sprite_delete) {
    int index = I(0);
    if (index < 0 || index >= static_cast<int>(g.data().sprites.size())) return Value(0.0);
    Sprite& s = g.data().sprites[index];
    s.frames.clear();
    s.frames.shrink_to_fit();
    s.masks.clear();
    s.exists = false;
    s.loaded = true;
    return Value(0.0);
}
FN(sprite_duplicate) {
    Sprite* s = g.sprite(I(0));
    if (!s) return Value(-1);
    Sprite copy = *s;
    copy.zdata = nullptr;
    return Value(g.addSprite(std::move(copy)));
}
FN(sprite_create_from_screen) {
    Framebuffer& fb = rd(g).fb();
    int x = I(0), y = I(1), w = I(2), h = I(3);
    Frame f;
    f.width = std::max(1, w);
    f.height = std::max(1, h);
    f.pixels.assign(static_cast<size_t>(f.width) * f.height, 0);
    for (int yy = 0; yy < f.height; ++yy)
        for (int xx = 0; xx < f.width; ++xx) {
            int sx = x + xx, sy = y + yy;
            if (sx >= 0 && sy >= 0 && sx < fb.width && sy < fb.height)
                f.pixels[static_cast<size_t>(yy) * f.width + xx] = fb.px[static_cast<size_t>(sy) * fb.width + sx] | 0xFF000000u;
        }
    Sprite s;
    s.name = "__screensprite";
    s.frames.push_back(std::move(f));
    s.xorigin = I(6);
    s.yorigin = I(7);
    buildCollisionMasks(s, false, 0, 1, 0, 0, 0, 0, 1);
    return Value(g.addSprite(std::move(s)));
}

FN(background_exists) { return Value(g.background(I(0)) != nullptr); }
FN(background_get_width) { Background* b = g.background(I(0)); return Value(b ? b->image.width : 0); }
FN(background_get_height) { Background* b = g.background(I(0)); return Value(b ? b->image.height : 0); }
FN(background_get_name) { Background* b = g.background(I(0)); return Value(b ? b->name : std::string()); }
bool loadBackgroundImage(Game& g, const std::string& gmPath, bool removeback, Background& out) {
    Sprite tmp;
    if (!loadSpriteImage(g, gmPath, 1, removeback, 0, 0, tmp) || tmp.frames.empty()) return false;
    out.image = std::move(tmp.frames[0]);
    return true;
}
FN(background_add) {
    Background b;
    b.name = "__newbackground";
    if (!loadBackgroundImage(g, S(0), n > 1 && a[1].truthy(), b)) return Value(-1);
    return Value(g.addBackground(std::move(b)));
}
FN(background_replace) {
    int index = I(0);
    if (index < 0 || index >= static_cast<int>(g.data().backgrounds.size())) return Value(0.0);
    Background b;
    if (!loadBackgroundImage(g, S(1), n > 2 && a[2].truthy(), b)) return Value(0.0);
    b.name = g.data().backgrounds[index].name;
    b.exists = b.loaded = true;
    g.data().backgrounds[index] = std::move(b);
    return Value(0.0);
}
FN(background_delete) {
    int index = I(0);
    if (index < 0 || index >= static_cast<int>(g.data().backgrounds.size())) return Value(0.0);
    Background& b = g.data().backgrounds[index];
    b.image = Frame{};
    b.exists = false;
    b.loaded = true;
    return Value(0.0);
}
FN(font_exists) { int f = I(0); return Value(f >= 0 && f < static_cast<int>(g.data().fonts.size()) && g.data().fonts[f].exists); }
FN(font_get_name) { int f = I(0); return Value(f >= 0 && f < static_cast<int>(g.data().fonts.size()) ? g.data().fonts[f].name : std::string()); }
Font* fontAt(Game& g, int index) {
    auto& fonts = g.data().fonts;
    return index >= 0 && index < static_cast<int>(fonts.size()) && fonts[index].exists ? &fonts[index] : nullptr;
}
FN(font_get_fontname) { Font* f = fontAt(g, I(0)); return Value(f ? f->sysName : std::string()); }
FN(font_get_bold) { Font* f = fontAt(g, I(0)); return Value(f && f->bold); }
FN(font_get_italic) { Font* f = fontAt(g, I(0)); return Value(f && f->italic); }
FN(font_get_first) { Font* f = fontAt(g, I(0)); return Value(f ? f->rangeStart : 0); }
FN(font_get_last) { Font* f = fontAt(g, I(0)); return Value(f ? f->rangeEnd : 0); }

bool makeSystemFont(Game& g, const std::string& name, double size, bool bold, bool italic, int first, int last, Font& out) {
    first = std::max(0, std::min(255, first));
    last = std::max(first, std::min(255, last));
    if (!g.platform().rasterizeFont(name, size, bold, italic, first, last, out)) {
        g.warnOnce("font:" + name, "no se pudo crear la fuente " + name);
        return false;
    }
    out.sysName = name;
    out.size = static_cast<int>(size);
    out.bold = bold;
    out.italic = italic;
    return true;
}

// font_add_sprite: each sprite frame is a character. Proportional fonts use the
// non-transparent columns of every frame; `sep` is the space between characters.
bool makeSpriteFont(Game& g, int spr, int first, bool prop, int sep, Font& out) {
    Sprite* s = g.sprite(spr);
    if (!s || s->frames.empty()) return false;
    int count = static_cast<int>(s->frames.size());
    first = std::max(0, std::min(255, first));
    out.rangeStart = first;
    out.rangeEnd = std::min(255, first + count - 1);
    out.glyphs.assign(0x600, 0);
    out.images.clear();
    int spaceWidth = s->frames[0].width;
    for (int k = 0; first + k <= out.rangeEnd; ++k) {
        const Frame& fr = s->frames[static_cast<size_t>(k)];
        int left = 0, right = fr.width - 1;
        if (prop) {
            left = fr.width;
            right = -1;
            for (int y = 0; y < fr.height; ++y)
                for (int x = 0; x < fr.width; ++x)
                    if (fr.pixels[static_cast<size_t>(y) * fr.width + x] >> 24) {
                        left = std::min(left, x);
                        right = std::max(right, x);
                    }
            if (right < left) {  // empty frame: a space a third of the sprite wide
                left = 0;
                right = std::max(0, spaceWidth / 3 - 1);
            }
        }
        int32_t* gl = &out.glyphs[static_cast<size_t>(first + k) * 6];
        gl[0] = left;
        gl[1] = 0;
        gl[2] = right - left + 1;
        gl[3] = fr.height;
        gl[4] = right - left + 1 + sep;
        gl[5] = 0;
        out.images.push_back(fr);
    }
    out.mapWidth = s->frames[0].width;
    out.mapHeight = s->frames[0].height;
    return true;
}
FN(font_add) {
    Font f;
    if (!makeSystemFont(g, S(0), R(1), n > 2 && a[2].truthy(), n > 3 && a[3].truthy(), n > 4 ? I(4) : 32, n > 5 ? I(5) : 127, f)) return Value(-1);
    f.name = "__newfont";
    return Value(g.addFont(std::move(f)));
}
FN(font_add_sprite) {
    Font f;
    if (!makeSpriteFont(g, I(0), I(1), n > 2 && a[2].truthy(), n > 3 ? I(3) : 0, f)) return Value(-1);
    f.name = "__newfont";
    return Value(g.addFont(std::move(f)));
}
FN(font_replace) {
    Font* old = fontAt(g, I(0));
    Font f;
    if (!old || !makeSystemFont(g, S(1), R(2), n > 3 && a[3].truthy(), n > 4 && a[4].truthy(), n > 5 ? I(5) : 32, n > 6 ? I(6) : 127, f)) return Value(0.0);
    f.name = old->name;
    f.exists = true;
    *old = std::move(f);
    return Value(0.0);
}
FN(font_replace_sprite) {
    Font* old = fontAt(g, I(0));
    Font f;
    if (!old || !makeSpriteFont(g, I(1), I(2), n > 3 && a[3].truthy(), n > 4 ? I(4) : 0, f)) return Value(0.0);
    f.name = old->name;
    f.exists = true;
    *old = std::move(f);
    return Value(0.0);
}
FN(font_delete) { if (Font* f = fontAt(g, I(0))) { *f = Font(); } return Value(0.0); }

// ---------------------------------------------------------------- tiles
TileState* findTile(Game& g, int id) {
    for (auto& t : g.room().tiles)
        if (t.id == id) return &t;
    return nullptr;
}
FN(tile_exists) { return Value(findTile(g, I(0)) != nullptr); }
FN(tile_delete) {
    auto& tiles = g.room().tiles;
    int id = I(0);
    tiles.erase(std::remove_if(tiles.begin(), tiles.end(), [&](const TileState& t) { return t.id == id; }), tiles.end());
    return Value(0.0);
}
FN(tile_set_alpha) { if (TileState* t = findTile(g, I(0))) t->alpha = R(1); return Value(0.0); }
FN(tile_set_visible) { if (TileState* t = findTile(g, I(0))) t->visible = a[1].truthy(); return Value(0.0); }
FN(tile_set_position) { if (TileState* t = findTile(g, I(0))) { t->x = R(1); t->y = R(2); } return Value(0.0); }
FN(tile_set_depth) { if (TileState* t = findTile(g, I(0))) t->depth = R(1); return Value(0.0); }
FN(tile_set_blend) { if (TileState* t = findTile(g, I(0))) t->blend = I(1); return Value(0.0); }
FN(tile_get_x) { TileState* t = findTile(g, I(0)); return Value(t ? t->x : 0.0); }
FN(tile_get_y) { TileState* t = findTile(g, I(0)); return Value(t ? t->y : 0.0); }
FN(tile_add) {
    TileState t;
    static int nextId = 20000000;
    t.id = nextId++;
    t.background = I(0);
    t.left = I(1);
    t.top = I(2);
    t.width = I(3);
    t.height = I(4);
    t.x = R(5);
    t.y = R(6);
    t.depth = R(7);
    g.room().tiles.push_back(t);
    return Value(t.id);
}
FN(tile_layer_hide) { for (auto& t : g.room().tiles) if (t.depth == R(0)) t.visible = false; return Value(0.0); }
FN(tile_layer_show) { for (auto& t : g.room().tiles) if (t.depth == R(0)) t.visible = true; return Value(0.0); }
FN(tile_layer_delete) {
    auto& tiles = g.room().tiles;
    double d = R(0);
    tiles.erase(std::remove_if(tiles.begin(), tiles.end(), [&](const TileState& t) { return t.depth == d; }), tiles.end());
    return Value(0.0);
}
FN(tile_layer_shift) { for (auto& t : g.room().tiles) if (t.depth == R(0)) { t.x += R(1); t.y += R(2); } return Value(0.0); }

// ---------------------------------------------------------------- particles
Particles& P(Game& g) { return g.particles(); }
FN(part_system_create) { return Value(P(g).createSystem()); }
FN(part_system_destroy) { if (PartSystem* s = P(g).system(I(0))) { s->alive = false; s->parts.clear(); s->emitters.clear(); } return Value(0.0); }
FN(part_system_exists) { return Value(P(g).system(I(0)) != nullptr); }
FN(part_system_clear) { if (PartSystem* s = P(g).system(I(0))) *s = PartSystem(); return Value(0.0); }
FN(part_system_draw_order) { if (PartSystem* s = P(g).system(I(0))) s->oldToNew = a[1].truthy(); return Value(0.0); }
FN(part_system_depth) { if (PartSystem* s = P(g).system(I(0))) s->depth = R(1); return Value(0.0); }
FN(part_system_position) { if (PartSystem* s = P(g).system(I(0))) { s->ox = R(1); s->oy = R(2); } return Value(0.0); }
FN(part_system_automatic_update) { if (PartSystem* s = P(g).system(I(0))) s->autoUpdate = a[1].truthy(); return Value(0.0); }
FN(part_system_automatic_draw) { if (PartSystem* s = P(g).system(I(0))) s->autoDraw = a[1].truthy(); return Value(0.0); }
FN(part_system_update) { if (PartSystem* s = P(g).system(I(0))) P(g).updateSystem(*s); return Value(0.0); }
FN(part_system_drawit) { if (PartSystem* s = P(g).system(I(0))) { bool ad = s->autoDraw; s->autoDraw = true; P(g).drawSystem(rd(g), *s); s->autoDraw = ad; } return Value(0.0); }
FN(part_particles_create) { P(g).create(I(0), R(1), R(2), I(3), I(4)); return Value(0.0); }
FN(part_particles_create_color) { P(g).create(I(0), R(1), R(2), I(3), I(5), I(4)); return Value(0.0); }
FN(part_particles_clear) { if (PartSystem* s = P(g).system(I(0))) s->parts.clear(); return Value(0.0); }
FN(part_particles_count) { PartSystem* s = P(g).system(I(0)); return Value(s ? static_cast<double>(s->parts.size()) : 0.0); }
FN(part_type_create) { return Value(P(g).createType()); }
FN(part_type_destroy) { if (PartType* t = P(g).type(I(0))) t->alive = false; return Value(0.0); }
FN(part_type_exists) { return Value(P(g).type(I(0)) != nullptr); }
FN(part_type_clear) { if (PartType* t = P(g).type(I(0))) *t = PartType(); return Value(0.0); }
FN(part_type_shape) { if (PartType* t = P(g).type(I(0))) { t->shape = I(1); t->useSprite = false; } return Value(0.0); }
FN(part_type_sprite) { if (PartType* t = P(g).type(I(0))) { t->useSprite = true; t->sprite = I(1); t->spriteAnimate = a[2].truthy(); t->spriteStretch = a[3].truthy(); t->spriteRandom = a[4].truthy(); } return Value(0.0); }
FN(part_type_size) { if (PartType* t = P(g).type(I(0))) { t->sizeMin = R(1); t->sizeMax = R(2); t->sizeIncr = R(3); t->sizeWiggle = R(4); } return Value(0.0); }
FN(part_type_scale) { if (PartType* t = P(g).type(I(0))) { t->xscale = R(1); t->yscale = R(2); } return Value(0.0); }
FN(part_type_orientation) { if (PartType* t = P(g).type(I(0))) { t->angMin = R(1); t->angMax = R(2); t->angIncr = R(3); t->angWiggle = R(4); t->angRelative = a[5].truthy(); } return Value(0.0); }
FN(part_type_color1) { if (PartType* t = P(g).type(I(0))) { t->colourMode = 0; t->c1 = I(1); } return Value(0.0); }
FN(part_type_color2) { if (PartType* t = P(g).type(I(0))) { t->colourMode = 1; t->c1 = I(1); t->c2 = I(2); } return Value(0.0); }
FN(part_type_color3) { if (PartType* t = P(g).type(I(0))) { t->colourMode = 2; t->c1 = I(1); t->c2 = I(2); t->c3 = I(3); } return Value(0.0); }
FN(part_type_color_mix) { if (PartType* t = P(g).type(I(0))) { t->colourMode = 3; t->c1 = I(1); t->c2 = I(2); } return Value(0.0); }
FN(part_type_color_rgb) {
    if (PartType* t = P(g).type(I(0))) {
        t->colourMode = 4;
        for (int k = 0; k < 6; ++k) t->range[k] = I(k + 1);
    }
    return Value(0.0);
}
FN(part_type_color_hsv) {
    if (PartType* t = P(g).type(I(0))) {
        t->colourMode = 5;
        for (int k = 0; k < 6; ++k) t->range[k] = I(k + 1);
    }
    return Value(0.0);
}
// Alpha always has three stops over the particle's life; two values put their mean in the middle.
FN(part_type_alpha1) { if (PartType* t = P(g).type(I(0))) t->alpha1 = t->alpha2 = t->alpha3 = R(1); return Value(0.0); }
FN(part_type_alpha2) { if (PartType* t = P(g).type(I(0))) { t->alpha1 = R(1); t->alpha2 = (R(1) + R(2)) / 2; t->alpha3 = R(2); } return Value(0.0); }
FN(part_type_alpha3) { if (PartType* t = P(g).type(I(0))) { t->alpha1 = R(1); t->alpha2 = R(2); t->alpha3 = R(3); } return Value(0.0); }
FN(part_type_blend) { if (PartType* t = P(g).type(I(0))) t->additive = a[1].truthy(); return Value(0.0); }
FN(part_type_life) { if (PartType* t = P(g).type(I(0))) { t->lifeMin = I(1); t->lifeMax = I(2); } return Value(0.0); }
FN(part_type_step) { if (PartType* t = P(g).type(I(0))) { t->stepNumber = I(1); t->stepType = I(2); } return Value(0.0); }
FN(part_type_death) { if (PartType* t = P(g).type(I(0))) { t->deathNumber = I(1); t->deathType = I(2); } return Value(0.0); }
FN(part_type_speed) { if (PartType* t = P(g).type(I(0))) { t->speedMin = R(1); t->speedMax = R(2); t->speedIncr = R(3); t->speedWiggle = R(4); } return Value(0.0); }
FN(part_type_direction) { if (PartType* t = P(g).type(I(0))) { t->dirMin = R(1); t->dirMax = R(2); t->dirIncr = R(3); t->dirWiggle = R(4); } return Value(0.0); }
FN(part_type_gravity) { if (PartType* t = P(g).type(I(0))) { t->gravity = R(1); t->gravityDir = R(2); } return Value(0.0); }
FN(part_emitter_create) {
    PartSystem* s = P(g).system(I(0));
    if (!s) return Value(-1);
    for (size_t k = 0; k < s->emitters.size(); ++k)
        if (!s->emitters[k].alive) { s->emitters[k] = Emitter(); return Value(static_cast<double>(k)); }
    s->emitters.emplace_back();
    return Value(static_cast<double>(s->emitters.size() - 1));
}
Emitter* emitter(Game& g, int sys, int em) {
    PartSystem* s = P(g).system(sys);
    if (!s || em < 0 || em >= static_cast<int>(s->emitters.size()) || !s->emitters[em].alive) return nullptr;
    return &s->emitters[em];
}
FN(part_emitter_destroy) { if (Emitter* e = emitter(g, I(0), I(1))) e->alive = false; return Value(0.0); }
FN(part_emitter_destroy_all) { if (PartSystem* s = P(g).system(I(0))) s->emitters.clear(); return Value(0.0); }
FN(part_emitter_exists) { return Value(emitter(g, I(0), I(1)) != nullptr); }
FN(part_emitter_clear) { if (Emitter* e = emitter(g, I(0), I(1))) *e = Emitter(); return Value(0.0); }
FN(part_emitter_region) {
    if (Emitter* e = emitter(g, I(0), I(1))) {
        e->xmin = R(2); e->xmax = R(3); e->ymin = R(4); e->ymax = R(5); e->shape = I(6); e->distribution = I(7);
    }
    return Value(0.0);
}
FN(part_emitter_burst) { P(g).burst(I(0), I(1), I(2), I(3)); return Value(0.0); }
FN(part_emitter_stream) { if (Emitter* e = emitter(g, I(0), I(1))) { e->streamType = I(2); e->streamNumber = I(3); } return Value(0.0); }
FN(effect_create_above) { P(g).effect(I(0), R(1), R(2), I(3), I(4), true); return Value(0.0); }
FN(effect_create_below) { P(g).effect(I(0), R(1), R(2), I(3), I(4), false); return Value(0.0); }
FN(effect_clear) { P(g).clearEffects(); return Value(0.0); }

} // namespace

void addDrawFunctions(std::vector<BuiltinFunction>& out) {
    const BuiltinFunction table[] = {
        REG(draw_sprite, 4, 4), REG(draw_sprite_ext, 9, 9), REG(draw_sprite_part, 8, 8),
        REG(draw_sprite_part_ext, 12, 12), REG(draw_sprite_stretched, 6, 6), REG(draw_sprite_stretched_ext, 8, 8),
        REG(draw_sprite_tiled, 4, 4), REG(draw_sprite_general, 16, 16), REG(draw_background, 3, 3),
        REG(draw_background_ext, 8, 8), REG(draw_background_stretched, 5, 5),
        REG(draw_background_stretched_ext, 7, 7), REG(draw_background_tiled, 3, 3), REG(draw_background_part, 7, 7),
        REG(draw_background_part_ext, 11, 11), REG(draw_text, 3, 3), REG(draw_text_ext, 5, 5),
        REG(draw_text_color, 8, 8), REG(draw_text_ext_color, 10, 10), REG(draw_text_transformed, 6, 6),
        REG(draw_text_ext_transformed, 8, 8), REG(draw_text_transformed_color, 11, 11),
        REG(draw_text_ext_transformed_color, 13, 13), REG(string_width, 1, 1), REG(string_height, 1, 1),
        REG(string_width_ext, 3, 3), REG(string_height_ext, 3, 3), REG(draw_set_color, 1, 1),
        REG(draw_get_color, 0, 0), REG(draw_set_alpha, 1, 1), REG(draw_get_alpha, 0, 0), REG(draw_set_font, 1, 1),
        REG(draw_set_halign, 1, 1), REG(draw_set_valign, 1, 1), REG(draw_set_blend_mode, 1, 1),
        REG(draw_set_blend_mode_ext, 2, 2), REG(d3d_set_fog, 4, 4), REG(draw_rectangle, 5, 5),
        REG(draw_rectangle_color, 9, 9), REG(draw_roundrect, 5, 5), REG(draw_ellipse, 5, 5),
        REG(draw_ellipse_color, 7, 7), REG(draw_circle, 4, 4), REG(draw_circle_color, 6, 6), REG(draw_line, 4, 4),
        REG(draw_line_width, 5, 5), REG(draw_line_color, 6, 6), REG(draw_line_width_color, 7, 7),
        REG(draw_point, 2, 2), REG(draw_point_color, 3, 3), REG(draw_triangle, 7, 7), REG(draw_triangle_color, 10, 10),
        REG(draw_clear, 1, 1), REG(draw_clear_alpha, 2, 2), REG(draw_getpixel, 2, 2), REG(draw_healthbar, 12, 12),
        REG(screen_redraw, 0, 0), REG(screen_refresh, 0, 0), REG(screen_save, 1, 1), REG(sprite_exists, 1, 1),
        REG(sprite_get_number, 1, 1), REG(sprite_get_width, 1, 1), REG(sprite_get_height, 1, 1),
        REG(sprite_get_xoffset, 1, 1), REG(sprite_get_yoffset, 1, 1), REG(sprite_get_name, 1, 1),
        REG(sprite_get_bbox_left, 1, 1), REG(sprite_get_bbox_right, 1, 1), REG(sprite_get_bbox_top, 1, 1),
        REG(sprite_get_bbox_bottom, 1, 1), REG(sprite_set_offset, 3, 3), REG(sprite_add, 6, 6),
        REG(sprite_replace, 7, 7), REG(sprite_add_sprite, 1, 1), REG(sprite_replace_sprite, 2, 2),
        REG(sprite_delete, 1, 1), REG(sprite_duplicate, 1, 1), REG(sprite_create_from_screen, 8, 8),
        REG(background_exists, 1, 1), REG(background_get_width, 1, 1), REG(background_get_height, 1, 1),
        REG(background_get_name, 1, 1), REG(background_add, 3, 3), REG(background_replace, 4, 4),
        REG(background_delete, 1, 1), REG(font_exists, 1, 1), REG(font_get_name, 1, 1),
        REG(font_get_fontname, 1, 1), REG(font_get_bold, 1, 1), REG(font_get_italic, 1, 1),
        REG(font_get_first, 1, 1), REG(font_get_last, 1, 1), REG(font_add, 6, 6), REG(font_add_sprite, 4, 4),
        REG(font_replace, 7, 7), REG(font_replace_sprite, 5, 5), REG(font_delete, 1, 1), REG(tile_exists, 1, 1),
        REG(tile_delete, 1, 1), REG(tile_set_alpha, 2, 2), REG(tile_set_visible, 2, 2),
        REG(tile_set_position, 3, 3), REG(tile_set_depth, 2, 2), REG(tile_set_blend, 2, 2), REG(tile_get_x, 1, 1),
        REG(tile_get_y, 1, 1), REG(tile_add, 8, 8), REG(tile_layer_hide, 1, 1), REG(tile_layer_show, 1, 1),
        REG(tile_layer_delete, 1, 1), REG(tile_layer_shift, 3, 3), REG(part_system_create, 0, 0),
        REG(part_system_draw_order, 2, 2), REG(part_type_step, 3, 3), REG(part_type_death, 3, 3),
        REG(part_type_color_rgb, 7, 7), REG(part_type_color_hsv, 7, 7),
        REG(part_system_destroy, 1, 1), REG(part_system_exists, 1, 1), REG(part_system_clear, 1, 1),
        REG(part_system_depth, 2, 2), REG(part_system_position, 3, 3), REG(part_system_automatic_update, 2, 2),
        REG(part_system_automatic_draw, 2, 2), REG(part_system_update, 1, 1), REG(part_system_drawit, 1, 1),
        REG(part_particles_create, 5, 5), REG(part_particles_create_color, 6, 6), REG(part_particles_clear, 1, 1),
        REG(part_particles_count, 1, 1), REG(part_type_create, 0, 0), REG(part_type_destroy, 1, 1),
        REG(part_type_exists, 1, 1), REG(part_type_clear, 1, 1), REG(part_type_shape, 2, 2),
        REG(part_type_sprite, 5, 5), REG(part_type_size, 5, 5), REG(part_type_scale, 3, 3),
        REG(part_type_orientation, 6, 6), REG(part_type_color1, 2, 2), REG(part_type_color2, 3, 3),
        REG(part_type_color3, 4, 4), REG(part_type_color_mix, 3, 3), REG(part_type_alpha1, 2, 2),
        REG(part_type_alpha2, 3, 3), REG(part_type_alpha3, 4, 4), REG(part_type_blend, 2, 2),
        REG(part_type_life, 3, 3), REG(part_type_speed, 5, 5), REG(part_type_direction, 5, 5),
        REG(part_type_gravity, 3, 3), REG(part_emitter_create, 1, 1), REG(part_emitter_destroy, 2, 2),
        REG(part_emitter_destroy_all, 1, 1), REG(part_emitter_exists, 2, 2), REG(part_emitter_clear, 2, 2),
        REG(part_emitter_region, 8, 8), REG(part_emitter_burst, 4, 4), REG(part_emitter_stream, 4, 4),
        REG(effect_create_above, 5, 5), REG(effect_create_below, 5, 5), REG(effect_clear, 0, 0),
    };
    out.insert(out.end(), std::begin(table), std::end(table));
    // British spellings and aliases.
    const std::pair<const char*, const char*> aliases[] = {
        {"draw_set_colour", "draw_set_color"}, {"draw_get_colour", "draw_get_color"},
        {"draw_text_colour", "draw_text_color"}, {"draw_text_ext_colour", "draw_text_ext_color"},
        {"draw_rectangle_colour", "draw_rectangle_color"}, {"draw_ellipse_colour", "draw_ellipse_color"},
        {"draw_circle_colour", "draw_circle_color"}, {"draw_line_colour", "draw_line_color"},
        {"draw_point_colour", "draw_point_color"}, {"draw_triangle_colour", "draw_triangle_color"},
        {"part_type_colour1", "part_type_color1"}, {"part_type_colour2", "part_type_color2"},
        {"part_type_colour3", "part_type_color3"}, {"part_type_colour_mix", "part_type_color_mix"},
        {"part_type_colour_rgb", "part_type_color_rgb"}, {"part_type_colour_hsv", "part_type_color_hsv"},
    };
    for (auto& al : aliases)
        for (const auto& f : table)
            if (std::string(f.name) == al.second) out.push_back(BuiltinFunction{al.first, f.fn, f.minArgs, f.maxArgs});
}

} // namespace gm8
