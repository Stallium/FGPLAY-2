// FGplay GameMaker 8 runtime — software renderer.
// GameMaker 8 games render at a small fixed resolution (320×180 here), so the
// runtime rasterizes pixel-exact on the CPU and the host scales the result with Metal.
#pragma once

#include <cstdint>
#include <string>
#include <vector>

#include "GMData.h"

namespace gm8 {

struct Framebuffer {
    int width = 0, height = 0;
    std::vector<uint32_t> px;  // BGRA8, opaque
    void resize(int w, int h);
};

// GameMaker blend factors (bm_zero … bm_src_alpha_sat).
enum BlendFactor : uint8_t {
    BfZero = 1, BfOne, BfSrcColor, BfInvSrcColor, BfSrcAlpha, BfInvSrcAlpha,
    BfDestAlpha, BfInvDestAlpha, BfDestColor, BfInvDestColor, BfSrcAlphaSat
};

class Renderer {
public:
    explicit Renderer(Framebuffer& fb) : fb_(fb) {}

    // View mapping: room coordinates → framebuffer pixels, clipped to the port.
    void setView(double xview, double yview, double wview, double hview, double xport, double yport,
                 double wport, double hport);
    void resetView();
    void setClip(int l, int t, int r, int b);
    void clear(int bgrColour);
    void clearRect(int bgrColour);

    // Draw state (GML draw_set_*).
    int colour = 0;
    double alpha = 1.0;
    int font = -1;
    int halign = 0, valign = 0;
    BlendFactor blendSrc = BfSrcAlpha, blendDst = BfInvSrcAlpha;
    bool fog = false;
    int fogColour = 0;
    void setBlendMode(int mode);
    void setBlendModeExt(int src, int dst);

    // Primitives (room coordinates).
    // Draws the source rectangle so that source pixel (pivotX, pivotY) lands on room (x, y);
    // scale and rotation (degrees, counter-clockwise) are applied around that pivot.
    void drawImage(const Frame& f, int srcX, int srcY, int srcW, int srcH, double x, double y, double pivotX,
                   double pivotY, double xscale, double yscale, double angle, int blend, double alpha);
    // Corner colours c1 top-left, c2 top-right, c3 bottom-right, c4 bottom-left.
    void drawImageColoured(const Frame& f, int srcX, int srcY, int srcW, int srcH, double x, double y,
                           double pivotX, double pivotY, double xscale, double yscale, double angle, int c1,
                           int c2, int c3, int c4, double alpha);
    // Tiles an image over the whole visible area (backgrounds).
    void drawTiled(const Frame& f, double x, double y, double xscale, double yscale, bool htiled, bool vtiled,
                   int blend, double alpha);
    void drawRect(double x1, double y1, double x2, double y2, int c1, int c2, int c3, int c4, double alpha,
                  bool outline);
    void drawEllipse(double x1, double y1, double x2, double y2, int cCentre, int cEdge, double alpha,
                     bool outline);
    void drawLine(double x1, double y1, double x2, double y2, double width, int c1, int c2, double alpha);
    void drawPoint(double x, double y, int c, double alpha);
    void drawTriangle(double x1, double y1, double x2, double y2, double x3, double y3, int c1, int c2, int c3,
                      double alpha, bool outline);

    // Text with a GameMaker bitmap font. lineHeight/maxWidth < 0 mean automatic/unbounded.
    void drawText(const Font* f, double x, double y, const std::string& text, double lineHeight, double maxWidth,
                  double xscale, double yscale, double angle, int c1, int c2, int c3, int c4, double alpha);
    static void textSize(const Font* f, const std::string& text, double lineHeight, double maxWidth, int& w,
                         int& h);
    static int fontLineHeight(const Font* f);

    Framebuffer& fb() { return fb_; }
    // Maps a framebuffer pixel back to room coordinates using the current view.
    void toRoom(double fx, double fy, double& rx, double& ry) const;

private:
    void blendPixel(int px, int py, uint32_t srcBGRA, double srcAlpha);
    void mapPoint(double x, double y, double& fx, double& fy) const;
    Framebuffer& fb_;
    double sx_ = 1, sy_ = 1, ox_ = 0, oy_ = 0;
    int clipL_ = 0, clipT_ = 0, clipR_ = 0, clipB_ = 0;  // inclusive-exclusive
};

// Splits GameMaker text into lines ('#' and CR/LF break, "\#" is a literal '#').
std::vector<std::string> gmTextLines(const Font* f, const std::string& text, double maxWidth);
int gmGlyphAdvance(const Font* f, unsigned char ch);

} // namespace gm8
