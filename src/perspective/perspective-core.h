/*
** perspective-core.h
**
** Software rasteriser for tilted, rotating map planes ("Mode 7" style) with
** per-pixel relief, textured walls, distance fog, cast shadows and
** camera-facing billboards.
**
** Some RPG Maker XP games draw their pseudo-3D world maps through a Ruby
** module that calls nine native operations. The engine exposes those
** operations to Ruby in binding/perspective-binding.cpp; this file and its
** siblings hold the pixel work itself. Nothing here depends on Ruby, SDL or
** the GL renderer: every entry point receives plain views of pixels and
** 16-bit tables, so the whole core can be compiled and tested on its own
** (tests/perspective-core).
**
** Numeric conventions shared by every file of the core:
**  - Images are 8-bit RGBA in memory order R, G, B, A with straight alpha,
**    row 0 at the top. That is the layout of the engine's Bitmap shadows.
**  - Tables are RGSS Tables: element (x, y, z) at x + xs * (y + ys * z).
**  - All arithmetic is 32-bit two's-complement with wrap-around. The game
**    script tunes its numbers against integer rounding, so every truncation,
**    floor and shift below is part of the visible result.
**  - Any read outside an image, table or atlas yields 0 / transparent and
**    any write outside one is dropped.
*/

#ifndef PERSPECTIVE_CORE_H
#define PERSPECTIVE_CORE_H

#include <cstddef>
#include <cstdint>
#include <vector>

namespace perspective
{

/* A writable window onto an RGBA8 image. A default-constructed view stands
 * for "no image": operations that need it do nothing. */
struct ImageView
{
	uint8_t *pixels = nullptr;
	int32_t width = 0;
	int32_t height = 0;
	int32_t pitch = 0; /* bytes from one row to the next */

	bool present() const
	{
		return pixels && width > 0 && height > 0;
	}

	bool contains(int32_t x, int32_t y) const
	{
		return x >= 0 && y >= 0 && x < width && y < height;
	}

	/* Address of pixel (x, y); the caller has checked contains(). */
	uint8_t *at(int32_t x, int32_t y) const
	{
		return pixels + static_cast<ptrdiff_t>(y) * pitch +
		       static_cast<ptrdiff_t>(x) * 4;
	}
};

/* A writable window onto an RGSS Table. */
struct TableView
{
	int16_t *cells = nullptr;
	int32_t xs = 0;
	int32_t ys = 0;
	int32_t zs = 0;

	bool present() const
	{
		return cells && xs > 0 && ys > 0 && zs > 0;
	}

	int64_t cellCount() const
	{
		return static_cast<int64_t>(xs) * ys * zs;
	}

	bool contains(int32_t x, int32_t y, int32_t z) const
	{
		return x >= 0 && y >= 0 && z >= 0 && x < xs && y < ys && z < zs;
	}

	int16_t read(int32_t x, int32_t y, int32_t z = 0) const
	{
		return contains(x, y, z) ? cells[offset(x, y, z)] : int16_t(0);
	}

	void write(int32_t x, int32_t y, int32_t z, int32_t value) const
	{
		if (contains(x, y, z))
			cells[offset(x, y, z)] = static_cast<int16_t>(static_cast<uint16_t>(value & 0xFFFF));
	}

	int64_t offset(int32_t x, int32_t y, int32_t z) const
	{
		return x + static_cast<int64_t>(xs) * (y + static_cast<int64_t>(ys) * z);
	}
};

/* ---- Layer configuration ------------------------------------------------ */

/* Scripts built for three tile layers pass nothing; later ones pass 1..8. */
const int32_t kDefaultLayerCount = 3;
const int32_t kMaxLayerCount = 8;

int32_t clampLayerCount(int32_t requested);

/* The compact tile atlas stores each texel in this many consecutive pixels:
 * the colour, then the per-layer heights followed by the shrub layer index
 * packed byte after byte. */
int32_t atlasPixelsPerTexel(int32_t layers);

/* ---- Bitmap helpers (apply_opacity, apply_zoom) ------------------------- */

/* Scales every alpha by (opacity + 1) / 256, opacity clamped to 0..255. */
void fadeAlpha(const ImageView &image, int32_t opacity);

/* Fills the whole destination from the source with 1/8-pixel steps, either
 * nearest-neighbour or a bilinear blend that ignores transparent neighbours
 * without renormalising. dst and src must not share pixels. */
void resampleImage(const ImageView &dst, const ImageView &src, bool smooth);

/* ---- Camera projection (compute_m7) -------------------------------------- */

/* The camera array of the game script, positions 0..15, exactly as given. */
struct ProjectionSetup
{
	int32_t tiltCos = 0;      /* 0: about 2048 * cos(tilt) */
	int32_t tiltSin = 0;      /* 1 */
	int32_t altitude = 0;     /* 2: eye height in map pixels */
	int32_t pivotRow = 0;     /* 3: screen row that always shows map row pivotRow */
	int32_t spreadSlope = 0;  /* 4: per-row factor of the horizontal scale */
	int32_t spreadOffset = 0; /* 5: constant term of the horizontal scale */
	int32_t horizonRow = 0;   /* 6: first row that is computed */
	int32_t turnCos = 0;      /* 7: about 2048 * cos(map rotation) */
	int32_t turnSin = 0;      /* 8 */
	int32_t eyeDistance = 0;  /* 9 */
	int32_t zoom = 0;         /* 10: 4096 is 1:1 */
	int32_t firstColumn = 0;  /* 11 */
	int32_t endColumn = 0;    /* 12: accepted, never used */
	int32_t firstRow = 0;     /* 13 */
	int32_t endRow = 0;       /* 14 */
	bool extendedRows = false;/* 15: the table holds twice the screen rows */
};

/* Writes, for every computed row, the map position seen by each column
 * (table planes 0 and 1), the fog of the row (row 0 of rowData) and its
 * relief and depth coefficients (row 1 of rowData). */
void projectRows(const TableView &table, const ImageView &rowData,
                 const ProjectionSetup &setup);

/* ---- Map preparation ------------------------------------------------------ */

/* One entry of the compact tile hash: { slot => [id per layer..., shrub] }. */
struct TileStack
{
	int32_t slot = 0;
	int32_t layerIds[kMaxLayerCount] = {};
	int32_t shrubLayer = 0;
};

/* Source images of the tile atlas. Autotile slots may be absent. */
struct TileArt
{
	ImageView tileset;
	ImageView tileHeights;
	ImageView autotileColour[7];
	ImageView autotileHeights[7];
};

/* draw_map_tileset: composes colours (top layer wins, alpha forced opaque)
 * and writes per-layer heights and the shrub index. */
void composeTileAtlas(const ImageView &atlas, const TileArt &art,
                      const TileStack *stacks, size_t count, int32_t layers);

/* refresh_map_tileset: rewrites colours only, bottom layer first. */
void recolourTileAtlas(const ImageView &atlas, const TileArt &art,
                       const TileStack *stacks, size_t count, int32_t layers);

/* One entry of the wall texture hash: { band => [tile, texture, frames, frame] }. */
struct WallSkin
{
	int32_t band = 0;
	int32_t tileValue = 0;
	ImageView texture;
	int32_t frameCount = 1;
	int32_t frameIndex = 0;
};

/* draw_textureset: fills 32-row bands of the 160-pixel-wide wall atlas with
 * face codes and transposed (and partly mirrored) wall textures. */
void composeWallAtlas(const ImageView &wallAtlas, const ImageView &autotileFaces,
                      const WallSkin *skins, size_t count);

/* draw_heightmap: per-pixel ground relief stretched from a small pattern
 * plus the stacked tile layer heights. */
void bakeHeightField(const TableView &heights, const ImageView &pattern,
                     const ImageView &atlas, const TableView &cells,
                     int32_t layers);

/* apply_lighting: lights and shadows from height changes along each row. */
void castTerrainLight(const TableView &heights);

/* Brightness added to a run of ground lit by a one-pixel step, as a function
 * of the run length (0..50): a smooth inverse-distance falloff of our own
 * that starts at +45 and fades to +1. */
int32_t stepGlow(int32_t runLength);

/* ---- Frame rendering (render_hm7) ---------------------------------------- */

enum class WallStacking
{
	FromTop,   /* each layer owns its own band, top layer highest (default) */
	FromBottom /* bands measured from the base; the top layer covers all */
};

/* A camera-facing sprite anchored on a base line between two screen points. */
struct Billboard
{
	int32_t leftX = 0;      /* first anchor column */
	int32_t leftRow = 0;    /* first anchor row (virtual) */
	int32_t rightX = 0;     /* second anchor column, exclusive */
	int32_t rightRow = 0;   /* second anchor row (virtual) */
	bool swapEnds = false;  /* the first row belongs to the right end */
	ImageView image;
	int32_t lift = 0;       /* height above ground, eighths of a map pixel */
	int32_t blend = 0;      /* 0 normal, 1 additive, 2 subtractive */
	int32_t frameWidth = 0; /* width of the animation frame on show */
	int32_t frameLeft = 0;  /* first image column of that frame */
};

/* The older six-element sprite form only gives the centre column and the
 * foot row: a flat base as wide as the image, centred on that column. */
Billboard centredBillboard(int32_t centreX, int32_t footRow, const ImageView &image,
                           int32_t lift, int32_t blend);

struct FrameSetup
{
	ImageView target;     /* output; columns never visited stay untouched */
	TableView projection; /* from projectRows */
	ImageView rowData;    /* the same row data projectRows wrote */
	TableView heights;    /* from bakeHeightField / castTerrainLight */
	ImageView atlas;      /* from composeTileAtlas */
	TableView cells;      /* compact tile + wall entries per map cell */
	ImageView wallAtlas;  /* from composeWallAtlas */

	bool wrapX = false;
	bool wrapY = false;
	int32_t cameraMode = 0;
	bool extendedRows = false;
	bool keepLastRow = false; /* do not black out walls on the nearest row */
	int32_t firstColumn = 0;
	int32_t endColumn = 0;    /* <= 0: target width */
	int32_t firstRow = 0;
	int32_t endRow = 0;       /* <= 0: target height */

	int32_t horizonRow = 0;
	int32_t scrollX = 0;      /* as given by the script */
	int32_t scrollY = 0;
	int32_t columnFilter = 0; /* 0 all, 1 even, 2 odd columns */
	int32_t screenShift = 0;

	int32_t layers = kDefaultLayerCount;
	WallStacking stacking = WallStacking::FromTop;

	/* Nearest first. Entries past kMaxBillboards are ignored. */
	const Billboard *billboards = nullptr;
	size_t billboardCount = 0;
};

/* Keeps the per-pixel sprite layer and the per-column state between frames
 * so that steady-state rendering allocates nothing. */
class FrameRenderer
{
public:
	static const size_t kMaxBillboards = 1024;

	/* Draws one frame and returns the camera lift (v_cam). */
	int32_t render(const FrameSetup &setup);

	/* One pending sprite pixel, waiting for the terrain to decide whether it
	 * shows (8 bytes per screen pixel). */
	struct Ink
	{
		uint8_t used;
		uint8_t blend;
		uint8_t opacity;
		uint8_t rgb[3];
		int16_t foot; /* screen row of the sprite base in this column */
	};

private:
	std::vector<Ink> ink_;
	std::vector<int32_t> inkRows_; /* inks still pending, per row */
	std::vector<int32_t> frontier_;
	int32_t inkWidth_ = 0;
	int32_t inkHeight_ = 0;

	friend class FramePass;
};

} // namespace perspective

#endif // PERSPECTIVE_CORE_H
