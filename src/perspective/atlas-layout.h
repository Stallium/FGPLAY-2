/*
** atlas-layout.h
**
** Addressing of the compact tile atlas shared by the map preparation code
** and the frame renderer.
**
** The atlas is 8 tiles wide; tile `slot` occupies the 32x32 block at block
** column slot mod 8 and block row floor(slot / 8). Each of its texels spans
** atlasPixelsPerTexel() pixels: the first holds the colour, the following
** ones hold metadata bytes in memory order - one height byte per layer (in
** eighths of a map pixel), then the shrub layer index.
*/

#ifndef PERSPECTIVE_ATLAS_LAYOUT_H
#define PERSPECTIVE_ATLAS_LAYOUT_H

#include "perspective-core.h"
#include "perspective-math.h"

namespace perspective
{

class TileAtlas
{
public:
	TileAtlas(const ImageView &image, int32_t layers)
		: image_(image), layers_(layers), span_(atlasPixelsPerTexel(layers))
	{}

	int32_t layers() const { return layers_; }

	/* First texel column / row of a compact tile, as 64-bit values so that
	 * absurd slots cannot overflow before the bounds check. */
	static int64_t slotLeft(int32_t slot)
	{
		return static_cast<int64_t>(wrap::floorMod(slot, 8)) * 32;
	}

	static int64_t slotTop(int32_t slot)
	{
		return static_cast<int64_t>(wrap::floorDiv(slot, 8)) * 32;
	}

	/* The pixels of texel (tx, ty), or nullptr when any of them lies
	 * outside the atlas image. */
	uint8_t *texel(int64_t tx, int64_t ty) const
	{
		if (!image_.present() || tx < 0 || ty < 0 || ty >= image_.height)
			return nullptr;
		const int64_t left = tx * span_;
		if (left + span_ > image_.width)
			return nullptr;
		return image_.at(static_cast<int32_t>(left), static_cast<int32_t>(ty));
	}

	/* Metadata byte `index` of a texel returned by texel(). Bytes are
	 * packed across the pixels that follow the colour pixel. */
	static uint8_t &meta(uint8_t *texelPixels, int32_t index)
	{
		return texelPixels[4 + index];
	}

	static const uint8_t &meta(const uint8_t *texelPixels, int32_t index)
	{
		return texelPixels[4 + index];
	}

private:
	ImageView image_;
	int32_t layers_;
	int32_t span_;
};

} // namespace perspective

#endif // PERSPECTIVE_ATLAS_LAYOUT_H
