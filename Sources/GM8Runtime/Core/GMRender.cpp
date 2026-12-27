// FGplay GameMaker 8 runtime — software renderer implementation.
#include "GMRender.h"

#include <algorithm>
#include <cmath>

namespace gm8 {

namespace {

constexpr double kPi = 3.14159265358979323846;

inline int clampi(int v, int lo, int hi) { return v < lo ? lo : (v > hi ? hi : v); }
inline double clamp01(double v) { return v < 0 ? 0 : (v > 1 ? 1 : v); }

inline int colR(int c) { return c & 0xFF; }
inline int colG(int c) { return (c >> 8) & 0xFF; }
inline int colB(int c) { return (c >> 16) & 0xFF; }

inline uint32_t packBGRA(int r, int g, int b, int a) {
    return static_cast<uint32_t>(clampi(b, 0, 255)) | (static_cast<uint32_t>(clampi(g, 0, 255)) << 8) |
           (static_cast<uint32_t>(clampi(r, 0, 255)) << 16) | (static_cast<uint32_t>(clampi(a, 0, 255)) << 24);
}

inline int lerpColour(int c1, int c2, double t) {
    t = clamp01(t);
    int r = static_cast<int>(colR(c1) + (colR(c2) - colR(c1)) * t);
    int g = static_cast<int>(colG(c1) + (colG(c2) - colG(c1)) * t);
    int b = static_cast<int>(colB(c1) + (colB(c2) - colB(c1)) * t);
    return r | (g << 8) | (b << 16);
}

} // namespace

void Framebuffer::resize(int w, int h) {
    if (w < 1) w = 1;
    if (h < 1) h = 1;
    if (w == width && h == height) return;
    width = w;
    height = h;
    px.assign(static_cast<size_t>(w) * h, 0xFF000000u);
}

void Renderer::setView(double xview, double yview, double wview, double hview, double xport, double yport,
                       double wport, double hport) {
    sx_ = wview != 0 ? wport / wview : 1;
    sy_ = hview != 0 ? hport / hview : 1;
    ox_ = xport - xview * sx_;
    oy_ = yport - yview * sy_;
    setClip(static_cast<int>(std::floor(xport)), static_cast<int>(std::floor(yport)),
            static_cast<int>(std::floor(xport + wport)), static_cast<int>(std::floor(yport + hport)));
}

void Renderer::resetView() {
    sx_ = sy_ = 1;
    ox_ = oy_ = 0;
    setClip(0, 0, fb_.width, fb_.height);
}

void Renderer::setClip(int l, int t, int r, int b) {
    clipL_ = clampi(l, 0, fb_.width);
    clipT_ = clampi(t, 0, fb_.height);
    clipR_ = clampi(r, 0, fb_.width);
    clipB_ = clampi(b, 0, fb_.height);
}

void Renderer::clear(int c) {
    uint32_t v = packBGRA(colR(c), colG(c), colB(c), 255);
    std::fill(fb_.px.begin(), fb_.px.end(), v);
}

void Renderer::clearRect(int c) {
    uint32_t v = packBGRA(colR(c), colG(c), colB(c), 255);
    for (int y = clipT_; y < clipB_; ++y) {
        uint32_t* row = &fb_.px[static_cast<size_t>(y) * fb_.width];
        std::fill(row + clipL_, row + clipR_, v);
    }
}

void Renderer::setBlendMode(int mode) {
    switch (mode) {
    case 1: blendSrc = BfSrcAlpha; blendDst = BfOne; break;          // bm_add
    case 2: blendSrc = BfSrcAlpha; blendDst = BfInvSrcColor; break;  // bm_max
    case 3: blendSrc = BfZero; blendDst = BfInvSrcColor; break;      // bm_subtract
    default: blendSrc = BfSrcAlpha; blendDst = BfInvSrcAlpha; break; // bm_normal
    }
}

void Renderer::setBlendModeExt(int src, int dst) {
    blendSrc = static_cast<BlendFactor>(clampi(src, 1, 11));
    blendDst = static_cast<BlendFactor>(clampi(dst, 1, 11));
}

void Renderer::mapPoint(double x, double y, double& fx, double& fy) const {
    fx = x * sx_ + ox_;
    fy = y * sy_ + oy_;
}

void Renderer::toRoom(double fx, double fy, double& rx, double& ry) const {
    rx = sx_ != 0 ? (fx - ox_) / sx_ : fx;
    ry = sy_ != 0 ? (fy - oy_) / sy_ : fy;
}

void Renderer::blendPixel(int px, int py, uint32_t src, double sa) {
    if (px < clipL_ || px >= clipR_ || py < clipT_ || py >= clipB_) return;
    if (sa <= 0 && blendSrc != BfOne && blendSrc != BfDestColor) return;
    uint32_t& d = fb_.px[static_cast<size_t>(py) * fb_.width + px];
    int sr = (src >> 16) & 0xFF, sg = (src >> 8) & 0xFF, sb = src & 0xFF;
    if (fog) {
        sr = colR(fogColour);
        sg = colG(fogColour);
        sb = colB(fogColour);
    }
    int dr = (d >> 16) & 0xFF, dg = (d >> 8) & 0xFF, db = d & 0xFF;
    if (blendSrc == BfSrcAlpha && blendDst == BfInvSrcAlpha) {
        if (sa >= 1.0) {
            d = packBGRA(sr, sg, sb, 255);
            return;
        }
        int a = static_cast<int>(sa * 256.0);
        d = packBGRA(dr + (((sr - dr) * a) >> 8), dg + (((sg - dg) * a) >> 8), db + (((sb - db) * a) >> 8), 255);
        return;
    }
    double s[3] = {sr / 255.0, sg / 255.0, sb / 255.0};
    double t[3] = {dr / 255.0, dg / 255.0, db / 255.0};
    double da = 1.0;
    auto factor = [&](BlendFactor f, int ch) -> double {
        switch (f) {
        case BfZero: return 0;
        case BfOne: return 1;
        case BfSrcColor: return s[ch];
        case BfInvSrcColor: return 1 - s[ch];
        case BfSrcAlpha: return sa;
        case BfInvSrcAlpha: return 1 - sa;
        case BfDestAlpha: return da;
        case BfInvDestAlpha: return 1 - da;
        case BfDestColor: return t[ch];
        case BfInvDestColor: return 1 - t[ch];
        case BfSrcAlphaSat: return std::min(sa, 1 - da);
        }
        return 0;
    };
    int out[3];
    for (int ch = 0; ch < 3; ++ch) {
        double v = s[ch] * factor(blendSrc, ch) + t[ch] * factor(blendDst, ch);
        out[ch] = static_cast<int>(clamp01(v) * 255.0 + 0.5);
    }
    d = packBGRA(out[0], out[1], out[2], 255);
}

// Rasterizes a transformed rectangle. sample(u, v, colourOut, alphaOut) returns false to skip.
template <typename Sampler>
static void rasterQuad(Renderer& r, int clipL, int clipT, int clipR, int clipB, double sx, double sy, double ox,
                       double oy, double x, double y, double pivotX, double pivotY, double w, double h,
                       double xscale, double yscale, double angle, Sampler&& sample,
                       void (Renderer::*blend)(int, int, uint32_t, double)) {
    if (xscale == 0 || yscale == 0 || w <= 0 || h <= 0) return;
    double rad = angle * kPi / 180.0;
    double c = std::cos(rad), s = std::sin(rad);
    if (angle == 0) { c = 1; s = 0; }
    // Corners in room space.
    double us[4] = {-pivotX, w - pivotX, w - pivotX, -pivotX};
    double vs[4] = {-pivotY, -pivotY, h - pivotY, h - pivotY};
    double minX = 1e300, minY = 1e300, maxX = -1e300, maxY = -1e300;
    for (int k = 0; k < 4; ++k) {
        double lu = us[k] * xscale, lv = vs[k] * yscale;
        double rx = x + lu * c + lv * s;
        double ry = y - lu * s + lv * c;
        double fx = rx * sx + ox, fy = ry * sy + oy;
        minX = std::min(minX, fx);
        maxX = std::max(maxX, fx);
        minY = std::min(minY, fy);
        maxY = std::max(maxY, fy);
    }
    int x0 = std::max(clipL, static_cast<int>(std::floor(minX)));
    int x1 = std::min(clipR, static_cast<int>(std::ceil(maxX)));
    int y0 = std::max(clipT, static_cast<int>(std::floor(minY)));
    int y1 = std::min(clipB, static_cast<int>(std::ceil(maxY)));
    if (x0 >= x1 || y0 >= y1) return;
    double invXs = 1.0 / xscale, invYs = 1.0 / yscale;
    for (int py = y0; py < y1; ++py) {
        double ry = (py + 0.5 - oy) / sy;
        double dy = ry - y;
        for (int px = x0; px < x1; ++px) {
            double rx = (px + 0.5 - ox) / sx;
            double dx = rx - x;
            double lu = dx * c - dy * s;
            double lv = dx * s + dy * c;
            double u = lu * invXs + pivotX;
            double v = lv * invYs + pivotY;
            if (u < 0 || v < 0 || u >= w || v >= h) continue;
            uint32_t colour;
            double a;
            if (!sample(u, v, colour, a)) continue;
            (r.*blend)(px, py, colour, a);
        }
    }
}

void Renderer::drawImage(const Frame& f, int srcX, int srcY, int srcW, int srcH, double x, double y,
                         double pivotX, double pivotY, double xscale, double yscale, double angle, int blend,
                         double a) {
    if (f.pixels.empty() || a <= 0) return;
    if (srcX < 0) { srcW += srcX; pivotX += srcX; srcX = 0; }
    if (srcY < 0) { srcH += srcY; pivotY += srcY; srcY = 0; }
    if (srcX + srcW > f.width) srcW = f.width - srcX;
    if (srcY + srcH > f.height) srcH = f.height - srcY;
    if (srcW <= 0 || srcH <= 0) return;
    int br = colR(blend), bg = colG(blend), bb = colB(blend);
    bool white = (blend & 0xFFFFFF) == 0xFFFFFF;
    const uint32_t* px = f.pixels.data();
    int stride = f.width;
    auto sample = [&](double u, double v, uint32_t& out, double& alpha) -> bool {
        int iu = srcX + static_cast<int>(u), iv = srcY + static_cast<int>(v);
        uint32_t t = px[static_cast<size_t>(iv) * stride + iu];
        int ta = static_cast<int>(t >> 24);
        if (ta == 0) return false;
        if (white) out = t;
        else {
            int r = ((t >> 16) & 0xFF) * br / 255, g = ((t >> 8) & 0xFF) * bg / 255, b = (t & 0xFF) * bb / 255;
            out = packBGRA(r, g, b, ta);
        }
        alpha = (ta / 255.0) * a;
        return true;
    };
    rasterQuad(*this, clipL_, clipT_, clipR_, clipB_, sx_, sy_, ox_, oy_, x, y, pivotX, pivotY, srcW, srcH, xscale,
               yscale, angle, sample, &Renderer::blendPixel);
}

void Renderer::drawImageColoured(const Frame& f, int srcX, int srcY, int srcW, int srcH, double x, double y,
                                 double pivotX, double pivotY, double xscale, double yscale, double angle, int c1,
                                 int c2, int c3, int c4, double a) {
    if (f.pixels.empty() || a <= 0) return;
    if (srcX + srcW > f.width) srcW = f.width - srcX;
    if (srcY + srcH > f.height) srcH = f.height - srcY;
    if (srcW <= 0 || srcH <= 0) return;
    const uint32_t* px = f.pixels.data();
    int stride = f.width;
    auto sample = [&](double u, double v, uint32_t& out, double& alpha) -> bool {
        int iu = srcX + static_cast<int>(u), iv = srcY + static_cast<int>(v);
        uint32_t t = px[static_cast<size_t>(iv) * stride + iu];
        int ta = static_cast<int>(t >> 24);
        if (ta == 0) return false;
        double tu = u / srcW, tv = v / srcH;
        int top = lerpColour(c1, c2, tu), bottom = lerpColour(c4, c3, tu);
        int c = lerpColour(top, bottom, tv);
        out = packBGRA(((t >> 16) & 0xFF) * colR(c) / 255, ((t >> 8) & 0xFF) * colG(c) / 255,
                       (t & 0xFF) * colB(c) / 255, ta);
        alpha = (ta / 255.0) * a;
        return true;
    };
    rasterQuad(*this, clipL_, clipT_, clipR_, clipB_, sx_, sy_, ox_, oy_, x, y, pivotX, pivotY, srcW, srcH, xscale,
               yscale, angle, sample, &Renderer::blendPixel);
}

void Renderer::drawTiled(const Frame& f, double x, double y, double xscale, double yscale, bool htiled,
                         bool vtiled, int blend, double a) {
    if (f.width <= 0 || f.height <= 0 || xscale <= 0 || yscale <= 0) return;
    double w = f.width * xscale, h = f.height * yscale;
    // Visible room area.
    double rl, rt, rr, rb;
    toRoom(clipL_, clipT_, rl, rt);
    toRoom(clipR_, clipB_, rr, rb);
    double startX = x, startY = y;
    if (htiled) startX = x - std::ceil((x - rl) / w) * w;
    if (vtiled) startY = y - std::ceil((y - rt) / h) * h;
    double endX = htiled ? rr : x + 0.5;
    double endY = vtiled ? rb : y + 0.5;
    for (double ty = startY; ty < endY; ty += h) {
        for (double tx = startX; tx < endX; tx += w) {
            drawImage(f, 0, 0, f.width, f.height, tx, ty, 0, 0, xscale, yscale, 0, blend, a);
            if (!htiled) break;
        }
        if (!vtiled) break;
    }
}

void Renderer::drawRect(double x1, double y1, double x2, double y2, int c1, int c2, int c3, int c4, double a,
                        bool outline) {
    if (x1 > x2) std::swap(x1, x2);
    if (y1 > y2) std::swap(y1, y2);
    double fx1, fy1, fx2, fy2;
    mapPoint(x1, y1, fx1, fy1);
    mapPoint(x2 + 1, y2 + 1, fx2, fy2);
    int ix1 = static_cast<int>(std::floor(fx1)), iy1 = static_cast<int>(std::floor(fy1));
    int ix2 = static_cast<int>(std::floor(fx2)), iy2 = static_cast<int>(std::floor(fy2));
    int w = std::max(1, ix2 - ix1), h = std::max(1, iy2 - iy1);
    bool flat = c1 == c2 && c2 == c3 && c3 == c4;
    for (int py = std::max(iy1, clipT_); py < std::min(iy2, clipB_); ++py) {
        for (int px = std::max(ix1, clipL_); px < std::min(ix2, clipR_); ++px) {
            if (outline && !(px == ix1 || px == ix2 - 1 || py == iy1 || py == iy2 - 1)) continue;
            int c = c1;
            if (!flat) {
                double tu = static_cast<double>(px - ix1) / w, tv = static_cast<double>(py - iy1) / h;
                c = lerpColour(lerpColour(c1, c2, tu), lerpColour(c4, c3, tu), tv);
            }
            blendPixel(px, py, packBGRA(colR(c), colG(c), colB(c), 255), a);
        }
    }
}

void Renderer::drawEllipse(double x1, double y1, double x2, double y2, int cc, int ce, double a, bool outline) {
    if (x1 > x2) std::swap(x1, x2);
    if (y1 > y2) std::swap(y1, y2);
    double fx1, fy1, fx2, fy2;
    mapPoint(x1, y1, fx1, fy1);
    mapPoint(x2 + 1, y2 + 1, fx2, fy2);
    double cx = (fx1 + fx2) / 2, cy = (fy1 + fy2) / 2;
    double rx = (fx2 - fx1) / 2, ry = (fy2 - fy1) / 2;
    if (rx <= 0 || ry <= 0) return;
    double edge = 1.0 - std::max(1.0 / rx, 1.0 / ry) * 1.2;
    for (int py = std::max(static_cast<int>(std::floor(fy1)), clipT_);
         py < std::min(static_cast<int>(std::ceil(fy2)), clipB_); ++py) {
        for (int px = std::max(static_cast<int>(std::floor(fx1)), clipL_);
             px < std::min(static_cast<int>(std::ceil(fx2)), clipR_); ++px) {
            double dx = (px + 0.5 - cx) / rx, dy = (py + 0.5 - cy) / ry;
            double d = std::sqrt(dx * dx + dy * dy);
            if (d > 1.0) continue;
            if (outline && d < edge) continue;
            int c = outline ? ce : lerpColour(cc, ce, d);
            blendPixel(px, py, packBGRA(colR(c), colG(c), colB(c), 255), a);
        }
    }
}

void Renderer::drawLine(double x1, double y1, double x2, double y2, double width, int c1, int c2, double a) {
    double fx1, fy1, fx2, fy2;
    mapPoint(x1 + 0.5, y1 + 0.5, fx1, fy1);
    mapPoint(x2 + 0.5, y2 + 0.5, fx2, fy2);
    double dx = fx2 - fx1, dy = fy2 - fy1;
    double len = std::sqrt(dx * dx + dy * dy);
    double half = std::max(0.5, width * std::max(sx_, sy_) / 2);
    if (len < 1e-9) {
        drawPoint(x1, y1, c1, a);
        return;
    }
    int minx = static_cast<int>(std::floor(std::min(fx1, fx2) - half)), maxx = static_cast<int>(std::ceil(std::max(fx1, fx2) + half));
    int miny = static_cast<int>(std::floor(std::min(fy1, fy2) - half)), maxy = static_cast<int>(std::ceil(std::max(fy1, fy2) + half));
    for (int py = std::max(miny, clipT_); py < std::min(maxy, clipB_); ++py) {
        for (int px = std::max(minx, clipL_); px < std::min(maxx, clipR_); ++px) {
            double qx = px + 0.5 - fx1, qy = py + 0.5 - fy1;
            double t = (qx * dx + qy * dy) / (len * len);
            if (t < -0.5 / len || t > 1 + 0.5 / len) continue;
            double dist = std::abs(qx * dy - qy * dx) / len;
            if (dist > half) continue;
            int c = lerpColour(c1, c2, t);
            blendPixel(px, py, packBGRA(colR(c), colG(c), colB(c), 255), a);
        }
    }
}

void Renderer::drawPoint(double x, double y, int c, double a) {
    double fx, fy;
    mapPoint(x, y, fx, fy);
    blendPixel(static_cast<int>(std::floor(fx)), static_cast<int>(std::floor(fy)), packBGRA(colR(c), colG(c), colB(c), 255), a);
}

void Renderer::drawTriangle(double x1, double y1, double x2, double y2, double x3, double y3, int c1, int c2,
                            int c3, double a, bool outline) {
    if (outline) {
        drawLine(x1, y1, x2, y2, 1, c1, c2, a);
        drawLine(x2, y2, x3, y3, 1, c2, c3, a);
        drawLine(x3, y3, x1, y1, 1, c3, c1, a);
        return;
    }
    double ax, ay, bx, by, cx, cy;
    mapPoint(x1, y1, ax, ay);
    mapPoint(x2, y2, bx, by);
    mapPoint(x3, y3, cx, cy);
    double area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
    if (std::abs(area) < 1e-9) return;
    int minx = static_cast<int>(std::floor(std::min({ax, bx, cx}))), maxx = static_cast<int>(std::ceil(std::max({ax, bx, cx})));
    int miny = static_cast<int>(std::floor(std::min({ay, by, cy}))), maxy = static_cast<int>(std::ceil(std::max({ay, by, cy})));
    for (int py = std::max(miny, clipT_); py < std::min(maxy, clipB_); ++py) {
        for (int px = std::max(minx, clipL_); px < std::min(maxx, clipR_); ++px) {
            double qx = px + 0.5, qy = py + 0.5;
            double w0 = ((bx - qx) * (cy - qy) - (by - qy) * (cx - qx)) / area;
            double w1 = ((cx - qx) * (ay - qy) - (cy - qy) * (ax - qx)) / area;
            double w2 = 1 - w0 - w1;
            if (w0 < 0 || w1 < 0 || w2 < 0) continue;
            int r = static_cast<int>(colR(c1) * w0 + colR(c2) * w1 + colR(c3) * w2);
            int g = static_cast<int>(colG(c1) * w0 + colG(c2) * w1 + colG(c3) * w2);
            int b = static_cast<int>(colB(c1) * w0 + colB(c2) * w1 + colB(c3) * w2);
            blendPixel(px, py, packBGRA(r, g, b, 255), a);
        }
    }
}

int gmGlyphAdvance(const Font* f, unsigned char ch) {
    if (!f || f->glyphs.size() < 0x600) return 0;
    if (ch < f->rangeStart || ch > f->rangeEnd) ch = static_cast<unsigned char>(f->rangeStart);
    return f->glyphs[ch * 6 + 4];
}

int Renderer::fontLineHeight(const Font* f) {
    if (!f || f->glyphs.size() < 0x600) return 12;
    int tallest = 0;
    for (int ch = f->rangeStart; ch <= f->rangeEnd && ch < 256; ++ch) tallest = std::max(tallest, f->glyphs[ch * 6 + 3]);
    return tallest > 0 ? tallest : 12;
}

std::vector<std::string> gmTextLines(const Font* f, const std::string& text, double maxWidth) {
    std::vector<std::string> lines;
    std::string cur;
    std::string word;
    int curW = 0, wordW = 0;
    auto flushWord = [&]() {
        cur += word;
        curW += wordW;
        word.clear();
        wordW = 0;
    };
    for (size_t i = 0; i < text.size(); ++i) {
        unsigned char ch = static_cast<unsigned char>(text[i]);
        if (ch == '\\' && i + 1 < text.size() && text[i + 1] == '#') {
            ch = '#';
            ++i;
        } else if (ch == '#' || ch == '\n' || ch == '\r') {
            if (ch == '\r' && i + 1 < text.size() && text[i + 1] == '\n') ++i;
            flushWord();
            lines.push_back(cur);
            cur.clear();
            curW = 0;
            continue;
        }
        int adv = gmGlyphAdvance(f, ch);
        if (maxWidth > 0 && ch == ' ') {
            if (curW + wordW > maxWidth && curW > 0) {
                lines.push_back(cur);
                cur.clear();
                curW = 0;
            }
            flushWord();
            cur.push_back(static_cast<char>(ch));
            curW += adv;
            continue;
        }
        word.push_back(static_cast<char>(ch));
        wordW += adv;
    }
    if (maxWidth > 0 && curW + wordW > maxWidth && curW > 0) {
        lines.push_back(cur);
        cur.clear();
        curW = 0;
    }
    flushWord();
    lines.push_back(cur);
    // Strip trailing spaces introduced by wrapping (GM8 keeps the space on the previous line).
    return lines;
}

static int lineWidth(const Font* f, const std::string& line) {
    int w = 0;
    for (unsigned char ch : line) w += gmGlyphAdvance(f, ch);
    return w;
}

void Renderer::textSize(const Font* f, const std::string& text, double lineHeight, double maxWidth, int& w, int& h) {
    auto lines = gmTextLines(f, text, maxWidth);
    int lh = lineHeight >= 0 ? static_cast<int>(lineHeight) : fontLineHeight(f);
    w = 0;
    for (auto& l : lines) w = std::max(w, lineWidth(f, l));
    h = static_cast<int>(lines.size()) * lh;
}

void Renderer::drawText(const Font* f, double x, double y, const std::string& text, double lineHeight,
                        double maxWidth, double xscale, double yscale, double angle, int c1, int c2, int c3, int c4,
                        double a) {
    if (!f || f->glyphs.size() < 0x600 || a <= 0) return;
    auto lines = gmTextLines(f, text, maxWidth);
    int lh = lineHeight >= 0 ? static_cast<int>(lineHeight) : fontLineHeight(f);
    int totalH = static_cast<int>(lines.size()) * lh;
    double cursorY = 0;
    if (valign == 1) cursorY = -(totalH / 2);
    else if (valign == 2) cursorY = -totalH;
    double rad = angle * kPi / 180.0;
    double cs = std::cos(rad), sn = std::sin(rad);
    if (angle == 0) { cs = 1; sn = 0; }
    bool flat = c1 == c2 && c2 == c3 && c3 == c4;
    for (auto& line : lines) {
        int width = lineWidth(f, line);
        double left = 0;
        if (halign == 1) left = -(width / 2);
        else if (halign == 2) left = -width;
        double cursorX = left;
        for (unsigned char ch : line) {
            unsigned char g = ch;
            if (g < f->rangeStart || g > f->rangeEnd) {
                cursorX += gmGlyphAdvance(f, ch);
                continue;
            }
            const int32_t* gl = &f->glyphs[g * 6];
            int gx = gl[0], gy = gl[1], gw = gl[2], gh = gl[3], adv = gl[4], off = gl[5];
            if (!f->images.empty()) {
                // Sprite font: the character's own image, tinted by the text colour.
                size_t index = static_cast<size_t>(g - f->rangeStart);
                if (index < f->images.size() && gw > 0 && gh > 0) {
                    double lx = (cursorX + off) * xscale, ly = cursorY * yscale;
                    double px = x + lx * cs + ly * sn;
                    double py = y - lx * sn + ly * cs;
                    int tint = flat || width <= 0 ? c1 : lerpColour(c1, c2, (cursorX - left + adv / 2.0) / width);
                    drawImage(f->images[index], gx, gy, gw, gh, px, py, 0, 0, xscale, yscale, angle, tint, a);
                }
                cursorX += adv;
                continue;
            }
            if (gw > 0 && gh > 0) {
                double lx = (cursorX + off) * xscale, ly = cursorY * yscale;
                double px = x + lx * cs + ly * sn;
                double py = y - lx * sn + ly * cs;
                int cl = c1, cr = c1, bl = c1, br = c1;
                if (!flat && width > 0) {
                    double t0 = (cursorX - left) / width, t1 = (cursorX - left + adv) / width;
                    cl = lerpColour(c1, c2, t0);
                    cr = lerpColour(c1, c2, t1);
                    bl = lerpColour(c4, c3, t0);
                    br = lerpColour(c4, c3, t1);
                }
                const uint8_t* amap = f->alpha.data();
                int mw = f->mapWidth;
                size_t asize = f->alpha.size();
                auto sample = [&](double u, double v, uint32_t& out, double& alpha) -> bool {
                    size_t idx = static_cast<size_t>(gy + static_cast<int>(v)) * mw + gx + static_cast<int>(u);
                    if (idx >= asize) return false;
                    int av = amap[idx];
                    if (av == 0) return false;
                    int c = cl;
                    if (!flat) c = lerpColour(lerpColour(cl, cr, u / gw), lerpColour(bl, br, u / gw), v / gh);
                    out = packBGRA(colR(c), colG(c), colB(c), av);
                    alpha = (av / 255.0) * a;
                    return true;
                };
                rasterQuad(*this, clipL_, clipT_, clipR_, clipB_, sx_, sy_, ox_, oy_, px, py, 0, 0, gw, gh, xscale,
                           yscale, angle, sample, &Renderer::blendPixel);
            }
            cursorX += adv;
        }
        cursorY += lh;
    }
}

} // namespace gm8
