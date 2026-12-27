#include "GMTitle.h"

#include <algorithm>
#include <cctype>
#include <initializer_list>
#include <unordered_set>

namespace gm8 {

namespace {

constexpr int kRoomsToLookAt = 8;
constexpr int kMaximumSide = 2048;

bool mentions(const std::string& name, std::initializer_list<const char*> words) {
    std::string lower = name;
    std::transform(lower.begin(), lower.end(), lower.begin(), [](unsigned char c) { return (char)std::tolower(c); });
    return std::any_of(words.begin(), words.end(), [&](const char* word) { return lower.find(word) != std::string::npos; });
}

bool isTitle(const std::string& name) { return mentions(name, {"title", "titul", "logo", "portada"}); }

template <typename T>
bool isValid(const std::vector<T>& items, int index) {
    return index >= 0 && index < (int)items.size() && items[(size_t)index].exists;
}

void blend(uint32_t& below, uint32_t above) {
    const uint32_t a = above >> 24, under = below >> 24;
    if (a == 0) return;
    if (a == 255 || under == 0) { below = above; return; }
    const uint32_t kept = under * (255 - a) / 255, alpha = a + kept;
    uint32_t mixed = alpha << 24;
    for (int shift = 0; shift < 24; shift += 8) {
        const uint32_t from = (below >> shift) & 0xFF, to = (above >> shift) & 0xFF;
        mixed |= ((from * kept + to * a + alpha / 2) / alpha) << shift;
    }
    below = mixed;
}

struct Canvas {
    Frame& frame;
    int left, top;

    // A piece of `source` at a place of the room, stretched when the size differs.
    void draw(const Frame& source, int sx, int sy, int sw, int sh, int x, int y, int w, int h) {
        if (source.width <= 0 || source.height <= 0 || sw <= 0 || sh <= 0 || w <= 0 || h <= 0) return;
        const int x0 = std::max(0, x - left), x1 = std::min(frame.width, x - left + w);
        const int y0 = std::max(0, y - top), y1 = std::min(frame.height, y - top + h);
        for (int py = y0; py < y1; py++) {
            const int fy = sy + (int)((long long)(py - (y - top)) * sh / h);
            if (fy < 0 || fy >= source.height) continue;
            for (int px = x0; px < x1; px++) {
                const int fx = sx + (int)((long long)(px - (x - left)) * sw / w);
                if (fx < 0 || fx >= source.width) continue;
                blend(frame.pixels[(size_t)py * frame.width + px], source.pixels[(size_t)fy * source.width + fx]);
            }
        }
    }
    void draw(const Frame& source, int x, int y) {
        draw(source, 0, 0, source.width, source.height, x, y, source.width, source.height);
    }
};

// The coloured squares authors use to see their invisible controllers in the editor.
bool isMarker(const Frame& image) {
    if (image.width > 32 || image.height > 32 || image.pixels.empty()) return false;
    return std::all_of(image.pixels.begin(), image.pixels.end(), [&](uint32_t p) { return p == image.pixels[0]; });
}

int likeness(GameData& data, const Room& room) {
    int score = 0, titles = 0;
    for (const RoomBackground& back : room.backgrounds) {
        if (!back.visible || !isValid(data.backgrounds, back.index)) continue;
        score = std::max(score, 3);
        if (isTitle(data.backgrounds[(size_t)back.index].name)) titles++;
    }
    for (const RoomInstance& instance : room.instances) {
        if (!isValid(data.objects, instance.object)) continue;
        const Object& object = data.objects[(size_t)instance.object];
        if (!object.visible || !isValid(data.sprites, object.spriteIndex)) continue;
        if (isTitle(object.name) || isTitle(data.sprites[(size_t)object.spriteIndex].name)) titles++;
    }
    score += std::min(titles, 2) * 10;
    if (mentions(room.name, {"title", "titul", "inicio", "start", "main", "portada"})) score += 4;
    if (mentions(room.name, {"load", "option", "opcion", "config", "credit", "init"})) score -= 6;
    return score;
}

void drawBackgrounds(GameData& data, const Room& room, bool foreground, Canvas& canvas) {
    for (const RoomBackground& back : room.backgrounds) {
        if (!back.visible || back.foreground != foreground || !isValid(data.backgrounds, back.index)) continue;
        data.ensureBackground(back.index);
        const Frame& image = data.backgrounds[(size_t)back.index].image;
        if (image.width <= 0 || image.height <= 0) continue;
        const int w = back.stretch ? room.width : image.width, h = back.stretch ? room.height : image.height;
        const int right = canvas.left + canvas.frame.width, bottom = canvas.top + canvas.frame.height;
        int x = back.x, y = back.y;
        if (back.tileH) x = canvas.left - (((canvas.left - back.x) % w) + w) % w;
        if (back.tileV) y = canvas.top - (((canvas.top - back.y) % h) + h) % h;
        for (int py = y; py < bottom; py += h) {
            for (int px = x; px < right; px += w) {
                canvas.draw(image, 0, 0, image.width, image.height, px, py, w, h);
                if (!back.tileH) break;
            }
            if (!back.tileV) break;
        }
    }
}

// The part of a picture that has something drawn on it.
Frame trimmed(const Frame& image) {
    int x0 = image.width, x1 = -1, y0 = image.height, y1 = -1;
    for (int y = 0; y < image.height; y++) {
        for (int x = 0; x < image.width; x++) {
            if ((image.pixels[(size_t)y * image.width + x] >> 24) < 8) continue;
            x0 = std::min(x0, x); x1 = std::max(x1, x);
            y0 = std::min(y0, y); y1 = std::max(y1, y);
        }
    }
    Frame out;
    if (x1 < x0) return out;
    out.width = x1 - x0 + 1;
    out.height = y1 - y0 + 1;
    out.pixels.reserve((size_t)out.width * out.height);
    for (int y = y0; y <= y1; y++) {
        const auto row = image.pixels.begin() + (long)((size_t)y * image.width);
        out.pixels.insert(out.pixels.end(), row + x0, row + x1 + 1);
    }
    return out;
}

bool paintRoom(GameData& data, const Room& room, Frame& out, Frame& logo) {
    const RoomView& view = room.views[0];
    const bool usesView = room.viewsEnabled && view.visible && view.viewW > 0 && view.viewH > 0;
    out.width = usesView ? view.viewW : room.width;
    out.height = usesView ? view.viewH : room.height;
    if (out.width < 80 || out.height < 60 || out.width > kMaximumSide || out.height > kMaximumSide) return false;
    // GameMaker keeps colours as blue, green, red.
    const uint32_t colour = 0xFF000000u | ((room.colour & 0xFF) << 16) | (room.colour & 0xFF00) | ((room.colour >> 16) & 0xFF);
    out.pixels.assign((size_t)out.width * out.height, room.clearScreen ? colour : 0xFF000000u);
    Canvas canvas{out, usesView ? view.viewX : 0, usesView ? view.viewY : 0};
    Frame letters;
    letters.width = out.width;
    letters.height = out.height;
    letters.pixels.assign(out.pixels.size(), 0);
    Canvas letterCanvas{letters, canvas.left, canvas.top};

    drawBackgrounds(data, room, false, canvas);
    // What is deeper goes first, tiles before the objects of the same depth.
    struct Piece { int depth; bool isObject; size_t index; };
    std::vector<Piece> pieces;
    for (size_t i = 0; i < room.tiles.size(); i++) pieces.push_back({room.tiles[i].depth, false, i});
    for (size_t i = 0; i < room.instances.size(); i++) {
        const int object = room.instances[i].object;
        if (isValid(data.objects, object) && data.objects[(size_t)object].visible)
            pieces.push_back({data.objects[(size_t)object].depth, true, i});
    }
    std::stable_sort(pieces.begin(), pieces.end(), [](const Piece& a, const Piece& b) {
        return a.depth != b.depth ? a.depth > b.depth : a.isObject < b.isObject;
    });
    for (const Piece& piece : pieces) {
        if (piece.isObject) {
            const RoomInstance& instance = room.instances[piece.index];
            const Object& object = data.objects[(size_t)instance.object];
            const int index = object.spriteIndex;
            if (!isValid(data.sprites, index)) continue;
            data.ensureSprite(index);
            const Sprite& sprite = data.sprites[(size_t)index];
            if (sprite.frames.empty() || isMarker(sprite.frames[0])) continue;
            const Frame& image = sprite.frames[0];
            const bool isLogo = (isTitle(object.name) || isTitle(sprite.name)) && image.width * 10 < out.width * 9;
            (isLogo ? letterCanvas : canvas).draw(image, instance.x - sprite.xorigin, instance.y - sprite.yorigin);
        } else {
            const RoomTile& tile = room.tiles[piece.index];
            if (!isValid(data.backgrounds, tile.background)) continue;
            data.ensureBackground(tile.background);
            canvas.draw(data.backgrounds[(size_t)tile.background].image, tile.tileX, tile.tileY, tile.width, tile.height,
                        tile.x, tile.y, tile.width, tile.height);
        }
    }
    drawBackgrounds(data, room, true, canvas);
    logo = trimmed(letters);

    // A plain colour or a gradient tells nothing about the game.
    std::unordered_set<uint32_t> colours;
    for (const Frame* image : {&logo, &out}) {
        for (size_t i = 0; i < image->pixels.size(); i += 3) {
            colours.insert(image->pixels[i] & 0xF8F8F8u);
            if (colours.size() >= 16) return true;
        }
    }
    return false;
}

}  // namespace

bool paintTitleScreen(GameData& data, Frame& out, Frame& logo) {
    std::vector<std::pair<int, int>> choices;  // score, position in the order of play
    for (int i = 0; i < kRoomsToLookAt && i < (int)data.roomOrder.size(); i++) {
        const int index = data.roomOrder[(size_t)i];
        if (index < 0 || index >= (int)data.rooms.size() || !data.rooms[(size_t)index].exists) continue;
        data.ensureRoom(index);
        const int score = likeness(data, data.rooms[(size_t)index]);
        if (score > 0) choices.push_back({score, i});
    }
    std::stable_sort(choices.begin(), choices.end(), [](const auto& a, const auto& b) { return a.first > b.first; });
    for (const auto& choice : choices)
        if (paintRoom(data, data.rooms[(size_t)data.roomOrder[(size_t)choice.second]], out, logo)) return true;
    return false;
}

}  // namespace gm8
