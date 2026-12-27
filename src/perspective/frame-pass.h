/*
** frame-pass.h
**
** Internal: the state of one render_hm7 call, split into phases.
**
**   1. setup       - frame geometry, column frontiers, the sprite ink layer;
**   2. early sprites - billboards whose base is on or below the nearest row;
**   3. row sweep   - virtual rows from near (bottom) to far (top); for every
**                    visited column the map is sampled, sprites waiting in
**                    line may be released, and the terrain column is raised
**                    from its top face down to the column frontier (painter's
**                    algorithm, nearer columns already own the rows below);
**   4. sky pass    - whatever no terrain covered becomes transparent, except
**                    sprite ink that sticks out above the terrain.
**
** Sprites are never drawn straight into the target. They leave "ink" in a
** per-pixel layer that the terrain resolves when it reaches the pixel,
** which is how a billboard ends up behind nearer terrain and in front of
** farther terrain. frame-renderer.cpp holds phases 1, 3 and 4;
** billboard-raster.cpp holds phase 2 and the sprite rasteriser.
*/

#ifndef PERSPECTIVE_FRAME_PASS_H
#define PERSPECTIVE_FRAME_PASS_H

#include "perspective-core.h"
#include "atlas-layout.h"
#include "perspective-math.h"

namespace perspective
{

/* Composes `ink` over `base` with the given opacity: normal, additive or
 * subtractive. The >> 8 (not / 255) is deliberate: a fully opaque normal
 * mix turns 255 into 254. `base` may be negative after subtractive fog;
 * callers clamp afterwards. */
inline int32_t mixInk(int32_t base, int32_t ink, int32_t opacity, int32_t blend)
{
	const int32_t weighted = (ink * opacity) >> 8;
	if (blend == 1)
		return base + weighted < 255 ? base + weighted : 255;
	if (blend == 2)
		return base - weighted > 0 ? base - weighted : 0;
	return wrap::floorShift(base * (255 - opacity) + ink * opacity, 8);
}

/* Per-row coefficients written by projectRows (see camera-projection.cpp). */
struct RowLight
{
	int32_t relief = 0;  /* screen rows per 32768 eighths of map height */
	int32_t depth = 0;   /* screen pixels per map pixel, times 4096 */
	int32_t fog[3] = {0, 0, 0};
	bool fogAdds = false;
};

/* What one visited column sees of the map on the current row. The colour,
 * alpha and layer heights are only fetched (fetchTexel) once the sample
 * turns out to be visible. */
struct GroundSample
{
	const int16_t *cellEntries; /* compact tile, then one wall entry per layer */
	int32_t u;                  /* position inside the 32x32 tile */
	int32_t v;
	uint8_t colour[3];
	uint8_t alpha;              /* atlas alpha, normally 0 or 255 */
	const uint8_t *layerHeight; /* one byte per layer, in the atlas */
	int32_t totalHeight;        /* eighths of a map pixel */
	int32_t shade;              /* light/shadow adjustment, 0 = none */
};

/* A run of wall rows of one column that belongs to one tile layer: depths
 * (rows below the top face) up to lastDepth, after the previous span. */
struct WallSpan
{
	int32_t lastDepth;
	int32_t above;         /* rows of the column above this layer */
	int32_t band;          /* rows the layer spans */
	int32_t texRows;       /* texture rows the layer shows (height / 8) */
	int32_t faceColumn;    /* face code = first wall atlas column of its strip */
	const uint8_t *faceRow; /* wall atlas row to read, nullptr when outside */
};

class FramePass
{
public:
	FramePass(FrameRenderer &owner, const FrameSetup &setup);

	int32_t run();

private:
	/* phase 1 */
	void prepareInk();

	/* row data */
	RowLight rowLightAt(int32_t row) const;
	int32_t reliefAt(int32_t row) const;
	int32_t depthAt(int32_t row) const;
	int32_t extrapolate(int32_t far, int32_t near, int32_t row) const;

	/* phase 3 */
	void sweepRow(int32_t y);
	bool sampleMap(int32_t x, GroundSample &sample) const;
	void fetchTexel(GroundSample &sample) const;
	int32_t layerRowsTotal(const GroundSample &sample, int32_t relief) const;
	int32_t planWalls(const GroundSample &sample, int32_t relief, WallSpan *spans) const;
	void leaveOffMap(int32_t x, int32_t screenRow);
	void raiseColumn(int32_t x, int32_t y, int32_t screenRow, const GroundSample &sample,
	                 int32_t top, int32_t excess, const RowLight &light);

	/* phase 4 */
	void skyPass();
	void resolveAlone(int32_t x, int32_t row);

	/* phase 2 and the sprite rasteriser (billboard-raster.cpp) */
	void releaseEarlyBillboards();
	void releaseInline(int32_t x, int32_t y);
	void rasterizeBillboard(const Billboard &b, int32_t y, int32_t startX, bool early);
	void deposit(int32_t x, int32_t row, const uint8_t *src, const RowLight *fog,
	             bool early, int32_t screenRow, int32_t visibleBase,
	             int32_t footOffset, int32_t blend);

	FrameRenderer::Ink &inkAt(int32_t x, int32_t row)
	{
		return owner_.ink_[static_cast<size_t>(row) * static_cast<size_t>(width_) +
		                   static_cast<size_t>(x)];
	}

	/* Pending ink at (x, row), or nullptr. Rows without any ink are told
	 * apart by a per-row count, so most terrain pixels never touch the ink
	 * layer at all. */
	FrameRenderer::Ink *inkIfAny(int32_t x, int32_t row)
	{
		if (owner_.inkRows_[static_cast<size_t>(row)] == 0)
			return nullptr;
		FrameRenderer::Ink &ink = inkAt(x, row);
		return ink.used ? &ink : nullptr;
	}

	void consumeInk(FrameRenderer::Ink &ink, int32_t row)
	{
		ink.used = 0;
		--owner_.inkRows_[static_cast<size_t>(row)];
	}

	FrameRenderer &owner_;
	const FrameSetup &s_;
	TileAtlas atlas_;

	/* geometry */
	int32_t width_;        /* target width */
	int32_t height_;       /* target height */
	int32_t layers_;
	int32_t entriesPerCell_;
	int32_t mapWidth_;
	int32_t mapHeight_;
	int32_t drawEnd_;      /* y_max: rows at or below are never written */
	int32_t writeEnd_;     /* min(drawEnd_, height_) */
	int32_t topRow_;       /* y_min */
	int32_t nearRow_;      /* first virtual row of the sweep (yHi - 1) */
	int32_t farRow_;       /* last virtual row of the sweep (yLo) */
	int32_t referenceRow_; /* Yref: virtual row just below the screen */
	int32_t shift_;        /* o_scr_y */
	int32_t scrollX_;      /* map offsets after the 2n+1 adjustment */
	int32_t scrollY_;
	int32_t columnBegin_;  /* x_min */
	int32_t columnEnd_;    /* x_max */
	int32_t columnParity_; /* 0 or 1 */
	int32_t columnStep_;   /* 1 or 2 */
	int32_t sweepFirst_;   /* first column the sweep visits (>= 0) */
	int32_t sweepEnd_;     /* min(x_max, width) */

	/* fast paths, set up once per frame or once per row */
	const int16_t *rowMapX_;  /* projection plane 0 of the current row, or nullptr */
	const int16_t *rowMapY_;  /* projection plane 1 of the current row, or nullptr */
	bool heightsCoverMap_;    /* every map pixel has its two height cells */

	/* coefficients of the nearest and farthest rows, for extrapolation */
	int32_t reliefFar_;
	int32_t reliefNear_;
	int32_t depthFar_;
	int32_t depthNear_;

	/* state */
	int32_t cameraLift_;
	size_t nextBillboard_;
	size_t billboardCount_;
};

} // namespace perspective

#endif // PERSPECTIVE_FRAME_PASS_H
