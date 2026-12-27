// FGplay GameMaker 8 runtime — GameMaker 8.0 executable reader.
//
// Layout notes (GameMaker 8.0, the format is community documented):
//   * The game data header starts at offset 2,000,000 (or a later multiple of
//     10,000 bytes) with the magic 1234321 followed by the version (800).
//   * A zlib-compressed settings block and the embedded D3DX8 DLL follow.
//   * The rest is protected by a 256-byte substitution table plus a
//     position-dependent swap pass, both reversible without any key.
//   * Every asset is an individually zlib-compressed record.
#include "GMData.h"

#include <zlib.h>

#include <cmath>
#include <cstdio>
#include <cstring>
#include <stdexcept>

namespace gm8 {

namespace {

constexpr uint32_t kMagic = 1234321;

struct Reader {
    const uint8_t* data;
    size_t size;
    size_t pos = 0;

    Reader(const uint8_t* d, size_t s, size_t p = 0) : data(d), size(s), pos(p) {}

    void need(size_t n) const {
        if (pos + n > size || pos + n < pos) throw std::runtime_error("unexpected end of data");
    }
    uint32_t u32() {
        need(4);
        uint32_t v;
        std::memcpy(&v, data + pos, 4);
        pos += 4;
        return v;
    }
    int32_t i32() { return static_cast<int32_t>(u32()); }
    bool flag() { return u32() != 0; }
    double f64() {
        need(8);
        double v;
        std::memcpy(&v, data + pos, 8);
        pos += 8;
        return v;
    }
    std::string str() {
        uint32_t n = u32();
        need(n);
        std::string s(reinterpret_cast<const char*>(data + pos), n);
        pos += n;
        return s;
    }
    const uint8_t* bytes(size_t n) {
        need(n);
        const uint8_t* p = data + pos;
        pos += n;
        return p;
    }
    void skip(size_t n) { need(n); pos += n; }
};

bool inflatePrefix(const uint8_t* data, size_t len, size_t maxOut, std::vector<uint8_t>& out) {
    z_stream zs{};
    if (inflateInit(&zs) != Z_OK) return false;
    out.resize(maxOut);
    zs.next_in = const_cast<Bytef*>(data);
    zs.avail_in = static_cast<uInt>(len);
    zs.next_out = out.data();
    zs.avail_out = static_cast<uInt>(maxOut);
    int rc = inflate(&zs, Z_SYNC_FLUSH);
    out.resize(zs.total_out);
    inflateEnd(&zs);
    return rc == Z_OK || rc == Z_STREAM_END || rc == Z_BUF_ERROR;
}

void decryptGM80(std::vector<uint8_t>& buf, size_t& cursor) {
    Reader r(buf.data(), buf.size(), cursor);
    size_t garbage1 = static_cast<size_t>(r.u32()) * 4;
    size_t garbage2 = static_cast<size_t>(r.u32()) * 4;
    r.skip(garbage1);
    uint8_t swap[256];
    std::memcpy(swap, r.bytes(256), 256);
    r.skip(garbage2);
    uint8_t reverse[256];
    for (int i = 0; i < 256; ++i) reverse[swap[i]] = static_cast<uint8_t>(i);
    size_t len = r.u32();
    size_t pos = r.pos;
    if (pos + len > buf.size()) throw std::runtime_error("encrypted block exceeds file");
    uint8_t* d = buf.data();
    // Pass 1, backwards: undo the substitution chained with the previous byte.
    for (size_t i = pos + len; i >= pos + 2; --i) {
        uint8_t prev = d[i - 2];
        uint8_t mix = static_cast<uint8_t>(prev + static_cast<uint8_t>(i - (pos + 1)));
        d[i - 1] = static_cast<uint8_t>(reverse[d[i - 1]] - mix);
    }
    // Pass 2, backwards: undo the position-dependent swaps.
    for (size_t i = pos + len; i-- > pos;) {
        size_t off = swap[(i - pos) & 0xFF];
        size_t b = (i >= pos + off) ? i - off : pos;
        if (b < pos) b = pos;
        std::swap(d[i], d[b]);
    }
    cursor = pos;
}

struct Chunk { const uint8_t* p; size_t n; };

std::vector<Chunk> assetChunks(Reader& r) {
    uint32_t count = r.u32();
    std::vector<Chunk> out;
    out.reserve(count);
    for (uint32_t i = 0; i < count; ++i) {
        uint32_t n = r.u32();
        out.push_back({r.bytes(n), n});
    }
    return out;
}

void readAction(Reader& r, Action& a) {
    r.u32();  // version
    a.libId = r.i32();
    a.actionId = r.i32();
    a.kind = r.i32();
    a.relativeAllowed = r.flag();
    a.isCondition = r.flag();
    a.appliesToSomething = r.flag();
    a.execType = r.i32();
    a.fnName = r.str();
    a.fnCode = r.str();
    a.paramCount = static_cast<int>(r.u32());
    uint32_t typeCount = r.u32();
    for (uint32_t i = 0; i < typeCount; ++i) {
        uint32_t t = r.u32();
        if (i < 8) a.paramTypes[i] = static_cast<int>(t);
    }
    a.appliesTo = r.i32();
    a.relative = r.flag();
    uint32_t argCount = r.u32();
    for (uint32_t i = 0; i < argCount; ++i) {
        std::string s = r.str();
        if (i < 8) a.params[i] = std::move(s);
    }
    a.invert = r.flag();
}

void readActions(Reader& r, std::vector<Action>& out) {
    uint32_t n = r.u32();
    out.resize(n);
    for (uint32_t i = 0; i < n; ++i) readAction(r, out[i]);
}

void skipExtensions(Reader& r) {
    if (r.u32() != 700) throw std::runtime_error("bad extensions header");
    uint32_t count = r.u32();
    for (uint32_t e = 0; e < count; ++e) {
        r.u32();
        r.str();
        r.str();
        uint32_t files = r.u32();
        for (uint32_t f = 0; f < files; ++f) {
            r.u32();
            r.str();
            r.u32();
            r.str();
            r.str();
            uint32_t fns = r.u32();
            for (uint32_t k = 0; k < fns; ++k) {
                r.u32();
                r.str();
                r.str();
                r.u32();
                r.u32();
                r.i32();
                for (int a = 0; a < 17; ++a) r.u32();
                r.u32();
            }
            uint32_t consts = r.u32();
            for (uint32_t k = 0; k < consts; ++k) {
                r.u32();
                r.str();
                r.str();
            }
        }
        uint32_t contents = r.u32();
        if (contents < 4) throw std::runtime_error("bad extension contents");
        r.u32();
        r.skip(contents - 4);
    }
}

void readSettings(const std::vector<uint8_t>& raw, Settings& s) {
    Reader r(raw.data(), raw.size());
    s.fullscreen = r.flag();
    s.interpolatePixels = r.flag();
    s.dontDrawBorder = r.flag();
    s.displayCursor = r.flag();
    s.scaling = r.i32();
    s.allowResize = r.flag();
    r.u32();  // window on top
    s.clearColour = r.u32();
    r.u32();  // set resolution
    r.u32();  // colour depth
    r.u32();  // resolution
    r.u32();  // frequency
    r.u32();  // dont show buttons
    r.u32();  // vsync
    r.u32();  // disable screensaver
    s.f4Fullscreen = r.flag();
    r.u32();  // f1 help
    s.escCloseGame = r.flag();
    s.f5SaveF6Load = r.flag();
    s.f9Screenshot = r.flag();
    s.treatCloseAsEsc = r.flag();
    r.u32();  // priority
    r.u32();  // freeze on lose focus
    uint32_t loadingBar = r.u32();
    auto maybeData = [&]() {
        if (r.u32() != 0) r.skip(r.u32());
    };
    if (loadingBar != 0) {
        maybeData();
        maybeData();
    }
    maybeData();  // custom load image
    r.u32();      // transparent
    r.u32();      // translucency
    r.u32();      // scale progress bar
    s.showErrorMessages = r.flag();
    r.u32();  // log errors
    r.u32();  // always abort
    s.zeroUninitializedVars = r.flag();
}

std::string assetName(const Chunk& c, bool* exists) {
    std::vector<uint8_t> head;
    if (!inflatePrefix(c.p, c.n, 4096, head) || head.size() < 4) {
        *exists = false;
        return {};
    }
    Reader r(head.data(), head.size());
    if (r.u32() == 0) {
        *exists = false;
        return {};
    }
    *exists = true;
    try {
        return r.str();
    } catch (...) {
        return {};
    }
}

} // namespace

bool inflateAll(const uint8_t* data, size_t len, std::vector<uint8_t>& out) {
    z_stream zs{};
    if (inflateInit(&zs) != Z_OK) return false;
    out.clear();
    out.resize(len * 4 + 1024);
    zs.next_in = const_cast<Bytef*>(data);
    zs.avail_in = static_cast<uInt>(len);
    int rc = Z_OK;
    while (true) {
        zs.next_out = out.data() + zs.total_out;
        zs.avail_out = static_cast<uInt>(out.size() - zs.total_out);
        rc = inflate(&zs, Z_NO_FLUSH);
        if (rc == Z_STREAM_END) break;
        if (rc != Z_OK && rc != Z_BUF_ERROR) break;
        if (zs.avail_out == 0) {
            out.resize(out.size() * 2);
            continue;
        }
        if (zs.avail_in == 0) break;
    }
    out.resize(zs.total_out);
    inflateEnd(&zs);
    return rc == Z_STREAM_END || (rc == Z_OK && zs.avail_in == 0);
}

static bool readFile(const std::string& path, std::vector<uint8_t>& out) {
    FILE* f = std::fopen(path.c_str(), "rb");
    if (!f) return false;
    std::fseek(f, 0, SEEK_END);
    long n = std::ftell(f);
    std::fseek(f, 0, SEEK_SET);
    if (n < 0) {
        std::fclose(f);
        return false;
    }
    out.resize(static_cast<size_t>(n));
    size_t got = n > 0 ? std::fread(out.data(), 1, static_cast<size_t>(n), f) : 0;
    std::fclose(f);
    return got == static_cast<size_t>(n);
}

static long findHeader(const std::vector<uint8_t>& exe) {
    if (exe.size() < 2000008 || exe[0] != 'M' || exe[1] != 'Z') return -1;
    for (size_t p = 2000000; p + 8 <= exe.size(); p += 10000) {
        uint32_t magic;
        std::memcpy(&magic, exe.data() + p, 4);
        if (magic == kMagic) return static_cast<long>(p);
    }
    return -1;
}

bool GameData::isGM80Executable(const std::string& exePath, int* versionOut) {
    FILE* f = std::fopen(exePath.c_str(), "rb");
    if (!f) return false;
    uint8_t mz[2] = {0, 0};
    bool ok = std::fread(mz, 1, 2, f) == 2 && mz[0] == 'M' && mz[1] == 'Z';
    bool found = false;
    if (ok) {
        for (long p = 2000000; !found; p += 10000) {
            if (std::fseek(f, p, SEEK_SET) != 0) break;
            uint32_t w[2];
            if (std::fread(w, 4, 2, f) != 2) break;
            if (w[0] == kMagic && w[1] == 800) {
                found = true;
                if (versionOut) *versionOut = static_cast<int>(w[1]);
            }
            if (p > 64000000) break;
        }
    }
    std::fclose(f);
    return found;
}

std::unique_ptr<GameData> GameData::load(const std::string& exePath, std::string& error) {
    auto g = std::make_unique<GameData>();
    if (!readFile(exePath, g->exe_)) {
        error = "No se pudo leer el ejecutable";
        return nullptr;
    }
    long header = findHeader(g->exe_);
    if (header < 0) {
        error = "No es un juego de GameMaker 8.0";
        return nullptr;
    }
    try {
        auto& buf = g->exe_;
        Reader r(buf.data(), buf.size(), static_cast<size_t>(header));
        r.u32();
        g->version = static_cast<int>(r.u32());
        if (g->version != 800) {
            error = "Versión de GameMaker no compatible";
            return nullptr;
        }
        r.u32();
        r.u32();
        uint32_t settingsLen = r.u32();
        std::vector<uint8_t> settings;
        if (!inflateAll(r.bytes(settingsLen), settingsLen, settings)) throw std::runtime_error("settings");
        readSettings(settings, g->settings);
        r.str();          // DLL name
        r.skip(r.u32());  // DLL data

        size_t cursor = r.pos;
        decryptGM80(buf, cursor);
        r = Reader(buf.data(), buf.size(), cursor);
        r.skip(static_cast<size_t>(r.u32()) * 4);  // garbage
        g->pro = r.flag();
        g->gameId = r.u32();
        r.skip(16);  // guid

        skipExtensions(r);

        auto expect800 = [&](const char* what) {
            uint32_t v = r.u32();
            if (v != 800) throw std::runtime_error(std::string("bad header: ") + what);
        };

        expect800("triggers");
        assetChunks(r);

        expect800("constants");
        uint32_t nconst = r.u32();
        for (uint32_t i = 0; i < nconst; ++i) {
            Constant c;
            c.name = r.str();
            c.expression = r.str();
            g->constants.push_back(std::move(c));
        }

        expect800("sounds");
        for (auto& c : assetChunks(r)) {
            Sound s;
            s.name = assetName(c, &s.exists);
            s.zdata = c.p;
            s.zlen = c.n;
            g->sounds.push_back(std::move(s));
        }

        expect800("sprites");
        for (auto& c : assetChunks(r)) {
            Sprite s;
            s.name = assetName(c, &s.exists);
            s.zdata = c.p;
            s.zlen = c.n;
            g->sprites.push_back(std::move(s));
        }

        expect800("backgrounds");
        for (auto& c : assetChunks(r)) {
            Background b;
            b.name = assetName(c, &b.exists);
            b.zdata = c.p;
            b.zlen = c.n;
            g->backgrounds.push_back(std::move(b));
        }

        std::vector<uint8_t> tmp;
        expect800("paths");
        for (auto& c : assetChunks(r)) {
            Path p;
            if (inflateAll(c.p, c.n, tmp) && tmp.size() >= 4) {
                Reader a(tmp.data(), tmp.size());
                if (a.u32() != 0) {
                    p.exists = true;
                    p.name = a.str();
                    a.u32();
                    p.smooth = a.u32() == 1;
                    p.closed = a.flag();
                    p.precision = a.i32();
                    uint32_t n = a.u32();
                    for (uint32_t k = 0; k < n; ++k) {
                        PathPoint pt;
                        pt.x = a.f64();
                        pt.y = a.f64();
                        pt.speed = a.f64();
                        p.points.push_back(pt);
                    }
                }
            }
            g->paths.push_back(std::move(p));
        }

        expect800("scripts");
        for (auto& c : assetChunks(r)) {
            Script s;
            if (inflateAll(c.p, c.n, tmp) && tmp.size() >= 4) {
                Reader a(tmp.data(), tmp.size());
                if (a.u32() != 0) {
                    s.exists = true;
                    s.name = a.str();
                    a.u32();
                    s.source = a.str();
                }
            }
            g->scripts.push_back(std::move(s));
        }

        expect800("fonts");
        for (auto& c : assetChunks(r)) {
            Font f;
            if (inflateAll(c.p, c.n, tmp) && tmp.size() >= 4) {
                Reader a(tmp.data(), tmp.size());
                if (a.u32() != 0) {
                    f.exists = true;
                    f.name = a.str();
                    a.u32();
                    f.sysName = a.str();
                    f.size = a.i32();
                    f.bold = a.flag();
                    f.italic = a.flag();
                    f.rangeStart = a.i32();
                    f.rangeEnd = a.i32();
                    f.glyphs.resize(0x600);
                    for (auto& v : f.glyphs) v = a.i32();
                    f.mapWidth = a.i32();
                    f.mapHeight = a.i32();
                    uint32_t n = a.u32();
                    const uint8_t* px = a.bytes(n);
                    f.alpha.assign(px, px + n);
                }
            }
            g->fonts.push_back(std::move(f));
        }

        expect800("timelines");
        for (auto& c : assetChunks(r)) {
            Timeline t;
            if (inflateAll(c.p, c.n, tmp) && tmp.size() >= 4) {
                Reader a(tmp.data(), tmp.size());
                if (a.u32() != 0) {
                    t.exists = true;
                    t.name = a.str();
                    a.u32();
                    uint32_t n = a.u32();
                    for (uint32_t k = 0; k < n; ++k) {
                        int moment = a.i32();
                        a.u32();
                        std::vector<Action> acts;
                        readActions(a, acts);
                        t.moments.emplace_back(moment, std::move(acts));
                    }
                }
            }
            g->timelines.push_back(std::move(t));
        }

        expect800("objects");
        for (auto& c : assetChunks(r)) {
            Object o;
            if (inflateAll(c.p, c.n, tmp) && tmp.size() >= 4) {
                Reader a(tmp.data(), tmp.size());
                if (a.u32() != 0) {
                    o.exists = true;
                    o.name = a.str();
                    a.u32();
                    o.spriteIndex = a.i32();
                    o.solid = a.flag();
                    o.visible = a.flag();
                    o.depth = a.i32();
                    o.persistent = a.flag();
                    o.parentIndex = a.i32();
                    o.maskIndex = a.i32();
                    uint32_t lists = a.u32();
                    for (uint32_t type = 0; type <= lists; ++type) {
                        while (true) {
                            int sub = a.i32();
                            if (sub < 0) break;
                            a.u32();
                            EventHandler h;
                            h.type = static_cast<int>(type);
                            h.sub = sub;
                            readActions(a, h.actions);
                            o.events.push_back(std::move(h));
                        }
                    }
                }
            }
            g->objects.push_back(std::move(o));
        }

        expect800("rooms");
        for (auto& c : assetChunks(r)) {
            Room rm;
            rm.name = assetName(c, &rm.exists);
            rm.zdata = c.p;
            rm.zlen = c.n;
            g->rooms.push_back(std::move(rm));
        }

        g->lastInstanceId = r.i32();
        g->lastTileId = r.i32();

        expect800("included files");
        assetChunks(r);

        expect800("help");
        r.skip(r.u32());

        if (r.u32() != 500) throw std::runtime_error("bad library init header");
        uint32_t nlib = r.u32();
        for (uint32_t i = 0; i < nlib; ++i) g->libraryInitCode.push_back(r.str());

        if (r.u32() != 700) throw std::runtime_error("bad room order header");
        uint32_t nro = r.u32();
        for (uint32_t i = 0; i < nro; ++i) g->roomOrder.push_back(r.i32());
    } catch (const std::exception& e) {
        error = std::string("Datos de GameMaker dañados: ") + e.what();
        return nullptr;
    }
    return g;
}

static void parseSpriteBody(Reader& a, Sprite& s) {
    s.xorigin = a.i32();
    s.yorigin = a.i32();
    uint32_t frames = a.u32();
    s.frames.clear();
    s.masks.clear();
    if (frames == 0) return;
    for (uint32_t i = 0; i < frames; ++i) {
        a.u32();
        Frame f;
        f.width = a.i32();
        f.height = a.i32();
        uint32_t n = a.u32();
        const uint8_t* px = a.bytes(n);
        f.pixels.resize(n / 4);
        std::memcpy(f.pixels.data(), px, (n / 4) * 4);
        s.frames.push_back(std::move(f));
    }
    s.perFrameMasks = a.flag();
    uint32_t nm = s.perFrameMasks ? frames : 1;
    for (uint32_t i = 0; i < nm; ++i) {
        a.u32();
        CollisionMask m;
        m.width = a.i32();
        m.height = a.i32();
        m.left = a.i32();
        m.right = a.i32();
        m.bottom = a.i32();
        m.top = a.i32();
        size_t count = static_cast<size_t>(m.width) * static_cast<size_t>(m.height);
        const uint8_t* bits = a.bytes(count * 4);
        m.bits.resize(count);
        for (size_t k = 0; k < count; ++k) m.bits[k] = (bits[k * 4] | bits[k * 4 + 1] | bits[k * 4 + 2] | bits[k * 4 + 3]) ? 1 : 0;
        s.masks.push_back(std::move(m));
    }
}

void GameData::ensureSprite(int index) {
    if (index < 0 || index >= static_cast<int>(sprites.size())) return;
    Sprite& s = sprites[index];
    if (s.loaded || !s.zdata) return;
    s.loaded = true;
    std::vector<uint8_t> raw;
    if (!inflateAll(s.zdata, s.zlen, raw) || raw.size() < 4) return;
    try {
        Reader a(raw.data(), raw.size());
        if (a.u32() == 0) return;
        a.str();
        a.u32();
        parseSpriteBody(a, s);
    } catch (...) {
        s.frames.clear();
        s.masks.clear();
    }
}

void GameData::ensureBackground(int index) {
    if (index < 0 || index >= static_cast<int>(backgrounds.size())) return;
    Background& b = backgrounds[index];
    if (b.loaded || !b.zdata) return;
    b.loaded = true;
    std::vector<uint8_t> raw;
    if (!inflateAll(b.zdata, b.zlen, raw) || raw.size() < 4) return;
    try {
        Reader a(raw.data(), raw.size());
        if (a.u32() == 0) return;
        a.str();
        a.u32();
        a.u32();
        int w = a.i32(), h = a.i32();
        if (w > 0 && h > 0) {
            uint32_t n = a.u32();
            const uint8_t* px = a.bytes(n);
            b.image.width = w;
            b.image.height = h;
            b.image.pixels.resize(n / 4);
            std::memcpy(b.image.pixels.data(), px, (n / 4) * 4);
        }
    } catch (...) {
        b.image = Frame{};
    }
}

void GameData::ensureSound(int index) {
    if (index < 0 || index >= static_cast<int>(sounds.size())) return;
    Sound& s = sounds[index];
    if (s.loaded || !s.zdata) return;
    s.loaded = true;
    std::vector<uint8_t> raw;
    if (!inflateAll(s.zdata, s.zlen, raw) || raw.size() < 4) return;
    try {
        Reader a(raw.data(), raw.size());
        if (a.u32() == 0) return;
        a.str();
        a.u32();
        s.kind = a.i32();
        s.extension = a.str();
        s.sourcePath = a.str();
        if (a.u32() != 0) {
            uint32_t n = a.u32();
            const uint8_t* d = a.bytes(n);
            s.data.assign(d, d + n);
        }
        a.u32();  // effects
        s.volume = a.f64();
        s.pan = a.f64();
        s.preload = a.flag();
    } catch (...) {
    }
}

void GameData::ensureRoom(int index) {
    if (index < 0 || index >= static_cast<int>(rooms.size())) return;
    Room& rm = rooms[index];
    if (rm.loaded || !rm.zdata) return;
    rm.loaded = true;
    std::vector<uint8_t> raw;
    if (!inflateAll(rm.zdata, rm.zlen, raw) || raw.size() < 4) return;
    try {
        Reader a(raw.data(), raw.size());
        if (a.u32() == 0) return;
        a.str();
        a.u32();
        rm.caption = a.str();
        rm.width = a.i32();
        rm.height = a.i32();
        rm.speed = a.i32();
        rm.persistent = a.flag();
        rm.colour = a.u32();
        rm.clearScreen = a.flag();
        rm.creationCode = a.str();
        uint32_t nbg = a.u32();
        for (uint32_t i = 0; i < nbg; ++i) {
            RoomBackground b;
            b.visible = a.flag();
            b.foreground = a.flag();
            b.index = a.i32();
            b.x = a.i32();
            b.y = a.i32();
            b.tileH = a.flag();
            b.tileV = a.flag();
            b.hspeed = a.i32();
            b.vspeed = a.i32();
            b.stretch = a.flag();
            if (i < 8) rm.backgrounds[i] = b;
        }
        rm.viewsEnabled = a.flag();
        uint32_t nv = a.u32();
        for (uint32_t i = 0; i < nv; ++i) {
            RoomView v;
            v.visible = a.flag();
            v.viewX = a.i32();
            v.viewY = a.i32();
            v.viewW = a.i32();
            v.viewH = a.i32();
            v.portX = a.i32();
            v.portY = a.i32();
            v.portW = a.i32();
            v.portH = a.i32();
            v.hborder = a.i32();
            v.vborder = a.i32();
            v.hspeed = a.i32();
            v.vspeed = a.i32();
            v.follow = a.i32();
            if (i < 8) rm.views[i] = v;
        }
        uint32_t ni = a.u32();
        rm.instances.resize(ni);
        for (uint32_t i = 0; i < ni; ++i) {
            RoomInstance& inst = rm.instances[i];
            inst.x = a.i32();
            inst.y = a.i32();
            inst.object = a.i32();
            inst.id = a.i32();
            inst.creationCode = a.str();
        }
        uint32_t nt = a.u32();
        rm.tiles.resize(nt);
        for (uint32_t i = 0; i < nt; ++i) {
            RoomTile& t = rm.tiles[i];
            t.x = a.i32();
            t.y = a.i32();
            t.background = a.i32();
            t.tileX = a.i32();
            t.tileY = a.i32();
            t.width = a.i32();
            t.height = a.i32();
            t.depth = a.i32();
            t.id = a.i32();
        }
    } catch (...) {
    }
}

void buildCollisionMasks(Sprite& s, bool separate, int tolerance, int bboxMode, int left, int top,
                         int right, int bottom, int shape) {
    s.masks.clear();
    s.perFrameMasks = separate && s.frames.size() > 1;
    if (s.frames.empty()) return;
    int maxW = 0, maxH = 0;
    for (auto& f : s.frames) {
        if (f.width > maxW) maxW = f.width;
        if (f.height > maxH) maxH = f.height;
    }
    size_t count = s.perFrameMasks ? s.frames.size() : 1;
    for (size_t m = 0; m < count; ++m) {
        CollisionMask mask;
        mask.width = s.perFrameMasks ? s.frames[m].width : maxW;
        mask.height = s.perFrameMasks ? s.frames[m].height : maxH;
        mask.bits.assign(static_cast<size_t>(mask.width) * mask.height, 0);
        auto addFrame = [&](const Frame& f) {
            for (int y = 0; y < f.height && y < mask.height; ++y)
                for (int x = 0; x < f.width && x < mask.width; ++x) {
                    uint32_t px = f.pixels[static_cast<size_t>(y) * f.width + x];
                    if (static_cast<int>(px >> 24) > tolerance) mask.bits[static_cast<size_t>(y) * mask.width + x] = 1;
                }
        };
        if (s.perFrameMasks) addFrame(s.frames[m]);
        else for (auto& f : s.frames) addFrame(f);
        int l = mask.width, t = mask.height, r = -1, b = -1;
        if (bboxMode == 1) {
            l = 0; t = 0; r = mask.width - 1; b = mask.height - 1;
        } else if (bboxMode == 2) {
            l = left; t = top; r = right; b = bottom;
        } else {
            for (int y = 0; y < mask.height; ++y)
                for (int x = 0; x < mask.width; ++x)
                    if (mask.bits[static_cast<size_t>(y) * mask.width + x]) {
                        if (x < l) l = x;
                        if (x > r) r = x;
                        if (y < t) t = y;
                        if (y > b) b = y;
                    }
            if (r < 0) { l = 0; t = 0; r = 0; b = 0; }
        }
        if (l < 0) l = 0;
        if (t < 0) t = 0;
        if (r >= mask.width) r = mask.width - 1;
        if (b >= mask.height) b = mask.height - 1;
        mask.left = l; mask.top = t; mask.right = r; mask.bottom = b;
        double cx = (l + r) / 2.0, cy = (t + b) / 2.0;
        double rx = (r - l + 1) / 2.0, ry = (b - t + 1) / 2.0;
        for (int y = 0; y < mask.height; ++y)
            for (int x = 0; x < mask.width; ++x) {
                uint8_t& bit = mask.bits[static_cast<size_t>(y) * mask.width + x];
                bool inside = x >= l && x <= r && y >= t && y <= b;
                if (!inside) { bit = 0; continue; }
                if (shape == 1) bit = 1;
                else if (shape == 2) {
                    double dx = (x + 0.5 - (cx + 0.5)) / (rx > 0 ? rx : 1), dy = (y + 0.5 - (cy + 0.5)) / (ry > 0 ? ry : 1);
                    bit = (dx * dx + dy * dy) <= 1.0 ? 1 : 0;
                } else if (shape == 3) {
                    double dx = std::abs(x + 0.5 - (cx + 0.5)) / (rx > 0 ? rx : 1), dy = std::abs(y + 0.5 - (cy + 0.5)) / (ry > 0 ? ry : 1);
                    bit = (dx + dy) <= 1.0 ? 1 : 0;
                }
            }
        s.masks.push_back(std::move(mask));
    }
}

bool loadGmsprFile(const std::string& path, Sprite& out, std::string& error) {
    std::vector<uint8_t> file;
    if (!readFile(path, file)) {
        error = "missing";
        return false;
    }
    if (file.size() < 8) {
        error = "short";
        return false;
    }
    uint32_t magic, len;
    std::memcpy(&magic, file.data(), 4);
    std::memcpy(&len, file.data() + 4, 4);
    if (magic != kMagic || 8 + static_cast<size_t>(len) > file.size()) {
        error = "not a gmspr";
        return false;
    }
    std::vector<uint8_t> raw;
    if (!inflateAll(file.data() + 8, len, raw)) {
        error = "zlib";
        return false;
    }
    try {
        // Editor sprite format: frames followed by mask *settings*, not mask pixels.
        Reader a(raw.data(), raw.size());
        a.u32();  // version 800
        out.xorigin = a.i32();
        out.yorigin = a.i32();
        uint32_t frames = a.u32();
        out.frames.clear();
        out.masks.clear();
        for (uint32_t i = 0; i < frames; ++i) {
            a.u32();
            Frame f;
            f.width = a.i32();
            f.height = a.i32();
            uint32_t n = a.u32();
            const uint8_t* px = a.bytes(n);
            f.pixels.resize(n / 4);
            std::memcpy(f.pixels.data(), px, (n / 4) * 4);
            out.frames.push_back(std::move(f));
        }
        int shape = 0, tolerance = 0, separate = 0, bboxMode = 0, left = 0, right = 0, bottom = 0, top = 0;
        if (a.pos + 32 <= a.size) {
            shape = a.i32();
            tolerance = a.i32();
            separate = a.i32();
            bboxMode = a.i32();
            left = a.i32();
            right = a.i32();
            bottom = a.i32();
            top = a.i32();
        }
        buildCollisionMasks(out, separate != 0, tolerance, bboxMode, left, top, right, bottom, shape);
    } catch (const std::exception& e) {
        error = e.what();
        return false;
    }
    out.exists = true;
    out.loaded = true;
    return true;
}

} // namespace gm8
