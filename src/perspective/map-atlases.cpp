/*
** map-atlases.cpp
**
** Map preparation, part 1: the two atlases the frame renderer reads.
**
**  - The compact tile atlas (draw_map_tileset / refresh_map_tileset): one
**    32x32 block per distinct stack of tile layers, with the colour that
**    shows from above and the height of every layer.
**  - The wall atlas (draw_textureset): 32-row bands, 160 pixels wide. The
**    first 32 columns of a band hold face codes (byte 0 only); the next four
**    32-column strips hold the four wall faces, transposed so that a column
**    of the source texture becomes a row of the band.
*/

#include "perspective-core.h"
#include "perspective-math.h"
#include "atlas-layout.h"

#include <algorithm>

namespace perspective
{

int32_t clampLayerCount(int32_t requested)
{
	return std::min(std::max(requested, int32_t(1)), kMaxLayerCount);
}

int32_t atlasPixelsPerTexel(int32_t layers)
{
	return (clampLayerCount(layers) + 8) >> 2;
}

namespace
{

/* Where the 32x32 art of one tile id comes from. */
struct TileSource
{
	ImageView colour;
	ImageView heights; /* may be absent when only colours are needed */
	int64_t left = 0;
	int64_t top = 0;
	bool usable = false;
};

bool inside(const ImageView &image, int64_t x, int64_t y)
{
	return x >= 0 && y >= 0 && x < image.width && y < image.height;
}

/* Tile ids follow RPG Maker XP: below 48 nothing, 48..383 the seven
 * autotiles (48 ids each, the variant picks a 32x32 cell of the expanded
 * 256x192 sheet), 384 and up the tileset, eight tiles per row. */
TileSource locateTile(int32_t id, const TileArt &art, bool needHeights)
{
	TileSource src;
	if (id >= 384)
	{
		const int32_t index = id - 384;
		src.colour = art.tileset;
		src.heights = art.tileHeights;
		src.left = static_cast<int64_t>(index % 8) * 32;
		src.top = static_cast<int64_t>(index / 8) * 32;
		src.usable = true;
	}
	else if (id >= 48)
	{
		const int32_t sheet = id / 48 - 1;
		const int32_t variant = id % 48;
		src.colour = art.autotileColour[sheet];
		src.heights = art.autotileHeights[sheet];
		src.left = (variant % 8) * 32;
		src.top = (variant / 8) * 32;
		src.usable = src.colour.present() &&
		             (!needHeights || src.heights.present());
	}
	return src;
}

uint8_t heightSample(const ImageView &heights, int64_t x, int64_t y)
{
	/* Height art is greyscale; the red channel carries the value. */
	if (!inside(heights, x, y))
		return 0;
	return heights.at(static_cast<int32_t>(x), static_cast<int32_t>(y))[0];
}

const uint8_t *colourSample(const ImageView &colour, int64_t x, int64_t y)
{
	if (!inside(colour, x, y))
		return nullptr;
	return colour.at(static_cast<int32_t>(x), static_cast<int32_t>(y));
}

} // namespace

void composeTileAtlas(const ImageView &atlasImage, const TileArt &art,
                      const TileStack *stacks, size_t count, int32_t layers)
{
	if (!atlasImage.present() || !art.tileset.present() ||
	    !art.tileHeights.present() || !stacks)
		return;

	layers = clampLayerCount(layers);
	const TileAtlas atlas(atlasImage, layers);

	for (size_t n = 0; n < count; ++n)
	{
		const TileStack &stack = stacks[n];
		const int64_t blockLeft = TileAtlas::slotLeft(stack.slot);
		const int64_t blockTop = TileAtlas::slotTop(stack.slot);
		const uint8_t shrub = toByte(stack.shrubLayer);

		/* Top layer first: a texel keeps the first opaque colour it gets,
		 * lower layers only fill what is still transparent. */
		for (int32_t layer = layers - 1; layer >= 0; --layer)
		{
			const TileSource src = locateTile(stack.layerIds[layer], art, true);
			if (!src.usable)
				continue;

			for (int32_t ty = 0; ty < 32; ++ty)
			{
				for (int32_t tx = 0; tx < 32; ++tx)
				{
					uint8_t *dst = atlas.texel(blockLeft + tx, blockTop + ty);
					if (!dst)
						continue;
					TileAtlas::meta(dst, layers) = shrub;

					const int64_t sx = src.left + tx;
					const int64_t sy = src.top + ty;
					const uint8_t *in = colourSample(src.colour, sx, sy);
					if (!in)
						continue;
					TileAtlas::meta(dst, layer) = heightSample(src.heights, sx, sy);

					if (dst[3] == 0 && in[3] != 0)
					{
						dst[0] = in[0];
						dst[1] = in[1];
						dst[2] = in[2];
						dst[3] = 255;
					}
				}
			}
		}
	}
}

void recolourTileAtlas(const ImageView &atlasImage, const TileArt &art,
                       const TileStack *stacks, size_t count, int32_t layers)
{
	if (!atlasImage.present() || !art.tileset.present() || !stacks)
		return;

	layers = clampLayerCount(layers);
	const TileAtlas atlas(atlasImage, layers);

	for (size_t n = 0; n < count; ++n)
	{
		const TileStack &stack = stacks[n];
		const int64_t blockLeft = TileAtlas::slotLeft(stack.slot);
		const int64_t blockTop = TileAtlas::slotTop(stack.slot);

		/* Bottom layer first, so that upper layers paint over it. */
		for (int32_t layer = 0; layer < layers; ++layer)
		{
			const TileSource src = locateTile(stack.layerIds[layer], art, false);
			if (!src.usable)
				continue;

			for (int32_t ty = 0; ty < 32; ++ty)
			{
				for (int32_t tx = 0; tx < 32; ++tx)
				{
					const uint8_t *in = colourSample(src.colour, src.left + tx, src.top + ty);
					if (!in || in[3] == 0)
						continue;
					uint8_t *dst = atlas.texel(blockLeft + tx, blockTop + ty);
					if (!dst)
						continue;
					dst[0] = in[0];
					dst[1] = in[1];
					dst[2] = in[2];
					dst[3] = in[3];
				}
			}
		}
	}
}

namespace
{

/* Face codes: which wall strip a texel of the direction map selects. The
 * value doubles as the first column of that strip in the wall atlas. */
const uint8_t kFaceStrip1 = 32;
const uint8_t kFaceStrip2 = 64;
const uint8_t kFaceStrip3 = 96;
const uint8_t kFaceStrip4 = 128;

uint8_t faceCode(const uint8_t *px)
{
	if (px[0] != 0)
		return kFaceStrip1;
	if (px[1] != 0)
		return kFaceStrip2;
	if (px[2] != 0)
		return kFaceStrip3;
	return kFaceStrip4;
}

void putPixel(const ImageView &dst, int64_t x, int64_t y, const uint8_t *src)
{
	if (x < 0 || y < 0 || x >= dst.width || y >= dst.height)
		return;
	uint8_t *out = dst.at(static_cast<int32_t>(x), static_cast<int32_t>(y));
	out[0] = src[0];
	out[1] = src[1];
	out[2] = src[2];
	out[3] = src[3];
}

void putCode(const ImageView &dst, int64_t x, int64_t y, uint8_t code)
{
	if (x < 0 || y < 0 || x >= dst.width || y >= dst.height)
		return;
	dst.at(static_cast<int32_t>(x), static_cast<int32_t>(y))[0] = code;
}

/* Strips 2 and 3 are stored mirrored so that every face reads left to
 * right when seen from outside the block. */
int32_t stripColumn(int32_t strip, int32_t j)
{
	return (strip == 2 || strip == 3) ? 31 - j : j;
}

void writeBand(const ImageView &wallAtlas, const ImageView &faces,
               int32_t faceLeft, int32_t faceTop, bool facesInterleaved,
               const WallSkin &skin, int32_t firstWallStrip)
{
	const int32_t frames = skin.frameCount > 0 ? skin.frameCount : 1;
	const int32_t frame = skin.frameIndex > 0 ? skin.frameIndex : 0;
	const int64_t bandTop = static_cast<int64_t>(skin.band) * 32;

	for (int32_t i = 0; i < 32; ++i)
	{
		/* Animation frames are interleaved row by row in the texture. */
		const int32_t sourceRow = wrap::add(wrap::mul(i, frames), frame);
		const int32_t faceRow = facesInterleaved ? sourceRow : faceTop + i;

		for (int32_t j = 0; j < 32; ++j)
		{
			const int32_t fx = faceLeft + j;
			if (faces.contains(fx, faceRow))
				putCode(wallAtlas, j, bandTop + i, faceCode(faces.at(fx, faceRow)));
		}

		if (!skin.texture.present())
			continue;

		for (int32_t strip = 1; strip <= 4; ++strip)
		{
			const int32_t textureStrip = strip - 1 + firstWallStrip;
			for (int32_t j = 0; j < 32; ++j)
			{
				const int32_t sx = textureStrip * 32 + stripColumn(strip, j);
				if (!skin.texture.contains(sx, sourceRow))
					continue;
				putPixel(wallAtlas, strip * 32 + i, bandTop + j,
				         skin.texture.at(sx, sourceRow));
			}
		}
	}
}

} // namespace

void composeWallAtlas(const ImageView &wallAtlas, const ImageView &autotileFaces,
                      const WallSkin *skins, size_t count)
{
	if (!wallAtlas.present() || !skins)
		return;

	for (size_t n = 0; n < count; ++n)
	{
		const WallSkin &skin = skins[n];
		if (skin.tileValue >= 384)
		{
			/* Ordinary tile: strip 0 of the texture is its direction map
			 * and strips 1..4 its walls. */
			if (!skin.texture.present())
				continue;
			writeBand(wallAtlas, skin.texture, 0, 0, true, skin, 1);
		}
		else
		{
			/* Autotile: the direction map comes from the shared sheet at the
			 * variant's cell; the texture only holds the four walls. */
			if (!autotileFaces.present())
				continue;
			const int32_t left = wrap::floorMod(skin.tileValue, 8) * 32;
			const int32_t top = (wrap::floorMod(skin.tileValue, 48) / 8) * 32;
			writeBand(wallAtlas, autotileFaces, left, top, false, skin, 0);
		}
	}
}

} // namespace perspective
