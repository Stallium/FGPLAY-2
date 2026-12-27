#ifndef MAGNIFIER_H
#define MAGNIFIER_H

#include <algorithm>
#include <cmath>

// Where the magnifier (lupa) samples the game image and where it draws it.
// Dependency-free so the engine tests compile it on its own.
//
// The host draws the lens' frame over the game and sends its inner area in
// logical points of the game view, plus which part of the image to show:
// pan 0 puts the sampled window against the image's left (top) edge, 1
// against its right (bottom) edge. The host moves the pan with the lens, so
// the whole image can be read although the lens never leaves the screen.
// The image is enlarged without smoothing its pixels, all of the same size.

struct MagnifierRect {
    int x, y, w, h;
};

struct MagnifierSource {
    float x, y, w, h;
};

struct MagnifierBlit {
    // Texels of the image the frame is drawn from; row 0 is the top row. It
    // may start and end inside a texel.
    MagnifierSource source;
    // Drawable pixels, origin top-left.
    MagnifierRect target;
};

// lensX/Y/W/H: the lens' inner area in points. panX/panY: see above.
// zoom: enlargement over the image as shown on screen (1.5, 2, 3).
// pointScale: drawable pixels per point. imageW/H: size of the game image on
// the drawable, in pixels. sourceW/H: size of the texture it is drawn from.
// wholePixels: every texel takes a whole number of drawable pixels; the zoom
// is the nearest one that allows it.
// Returns false when there is nothing to draw.
inline bool magnifierBlit(float lensX, float lensY, float lensW, float lensH,
                          float panX, float panY, float zoom, float pointScale,
                          int imageW, int imageH, int sourceW, int sourceH,
                          bool wholePixels, MagnifierBlit *out)
{
    if (!(lensW > 0) || !(lensH > 0) || !(zoom >= 1) || !(zoom <= 8) ||
        !(pointScale > 0) || !std::isfinite(lensX) || !std::isfinite(lensY) ||
        imageW <= 0 || imageH <= 0 || sourceW <= 0 || sourceH <= 0)
        return false;

    const MagnifierRect target = {
        (int)std::lround(lensX * pointScale),
        (int)std::lround(lensY * pointScale),
        (int)std::lround(lensW * pointScale),
        (int)std::lround(lensH * pointScale)
    };
    if (target.w <= 0 || target.h <= 0)
        return false;

    // Drawable pixels per texel, never so few that the lens shows more than
    // the whole source.
    double scaleX = (double)zoom * imageW / sourceW;
    double scaleY = (double)zoom * imageH / sourceH;
    if (wholePixels) {
        scaleX = std::max(1.0, std::round(scaleX));
        scaleY = std::max(1.0, std::round(scaleY));
    }
    scaleX = std::max(scaleX, (double)target.w / sourceW);
    scaleY = std::max(scaleY, (double)target.h / sourceH);
    const double w = target.w / scaleX;
    const double h = target.h / scaleY;

    const double u = std::isfinite(panX) ? std::min(1.0, std::max(0.0, (double)panX)) : 0.5;
    const double v = std::isfinite(panY) ? std::min(1.0, std::max(0.0, (double)panY)) : 0.5;
    // Starts on a drawable pixel, so moving the lens moves the image evenly.
    out->source = {
        (float)(std::round(u * (sourceW - w) * scaleX) / scaleX),
        (float)(std::round(v * (sourceH - h) * scaleY) / scaleY),
        (float)w, (float)h
    };
    out->target = target;
    return true;
}

#endif // MAGNIFIER_H
