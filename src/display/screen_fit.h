#ifndef SCREEN_FIT_H
#define SCREEN_FIT_H

#include <algorithm>
#include <cmath>

// How large the game image is drawn on the screen, in device pixels.
// Dependency-free: tests compile it on its own.
//
// Only a whole number of device pixels per game pixel shows every game pixel
// at the same size. Fitting uses the whole number when it costs next to
// nothing of the image's size; the exact mode always does.
enum class ScreenFit
{
    // Fills the area, whatever the scale. The host already chose its size.
    Fill = 0,
    // As large as it fits, giving up to a twentieth for a whole scale.
    Fit = 1,
    // Whole scales only, when at least one fits.
    WholePixels = 2
};

inline double screenFitScale(int gameW, int gameH, int areaW, int areaH, ScreenFit fit)
{
    if (gameW <= 0 || gameH <= 0)
        return 0;
    const double largest = std::min(static_cast<double>(areaW) / gameW,
                                    static_cast<double>(areaH) / gameH);
    const double whole = std::floor(largest + 1e-6);
    if (whole < 1 || fit == ScreenFit::Fill)
        return largest;
    return fit == ScreenFit::WholePixels || whole >= largest * 0.95 ? whole : largest;
}

#endif // SCREEN_FIT_H
