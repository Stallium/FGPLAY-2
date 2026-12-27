/*
** raster-filters.cpp
**
** The two whole-bitmap helpers of the perspective core: alpha fading
** (apply_opacity) and 1/8-pixel resampling (apply_zoom).
*/

#include "perspective-core.h"
#include "perspective-math.h"

namespace perspective
{

void fadeAlpha(const ImageView &image, int32_t opacity)
{
	if (!image.present())
		return;

	const int32_t factor = clampByte(opacity) + 1;
	for (int32_t y = 0; y < image.height; ++y)
	{
		uint8_t *px = image.at(0, y);
		for (int32_t x = 0; x < image.width; ++x, px += 4)
			px[3] = static_cast<uint8_t>((px[3] * factor) >> 8);
	}
}

namespace
{

/* Where one destination coordinate lands in the source, in eighths. */
struct EighthStep
{
	int32_t whole; /* source pixel */
	int32_t part;  /* 0..7 towards the next one */
};

EighthStep locate(int32_t index, int32_t srcSize, int32_t dstSize)
{
	const int64_t scaled = static_cast<int64_t>(index) * srcSize * 8 / dstSize;
	const int32_t eighths = static_cast<int32_t>(scaled);
	EighthStep step;
	step.whole = eighths >> 3;
	step.part = eighths - step.whole * 8;
	return step;
}

void copyNearest(uint8_t *out, const ImageView &src, int32_t sx, int32_t sy)
{
	if (sx > src.width - 1)
		sx = src.width - 1;
	if (sy > src.height - 1)
		sy = src.height - 1;
	const uint8_t *in = src.at(sx, sy);
	out[0] = in[0];
	out[1] = in[1];
	out[2] = in[2];
	out[3] = in[3];
}

/* Bilinear blend in eighths. Transparent neighbours simply drop out of the
 * sum (their weight is not handed to the others), which darkens and thins
 * the borders of cut-outs; a fully transparent neighbourhood only clears
 * the destination alpha. */
void blendFour(uint8_t *out, const ImageView &src, EighthStep col, EighthStep row)
{
	const int32_t x0 = col.whole;
	const int32_t y0 = row.whole;
	const int32_t x1 = (x0 + 1 < src.width) ? x0 + 1 : x0;
	const int32_t y1 = (y0 + 1 < src.height) ? y0 + 1 : y0;

	const uint8_t *corner[4] = {
		src.at(x0, y0), src.at(x1, y0), src.at(x0, y1), src.at(x1, y1)
	};
	const int32_t weight[4] = {
		(8 - row.part) * (8 - col.part),
		(8 - row.part) * col.part,
		row.part * (8 - col.part),
		row.part * col.part
	};

	bool anyVisible = false;
	int32_t sum[4] = {0, 0, 0, 0};
	for (int k = 0; k < 4; ++k)
	{
		if (corner[k][3] == 0)
			continue;
		anyVisible = true;
		for (int c = 0; c < 4; ++c)
			sum[c] += weight[k] * corner[k][c];
	}

	if (!anyVisible)
	{
		out[3] = 0;
		return;
	}
	for (int c = 0; c < 4; ++c)
		out[c] = static_cast<uint8_t>(sum[c] >> 6);
}

} // namespace

void resampleImage(const ImageView &dst, const ImageView &src, bool smooth)
{
	if (!dst.present() || !src.present())
		return;

	for (int32_t i = 0; i < dst.height; ++i)
	{
		const EighthStep row = locate(i, src.height, dst.height);
		uint8_t *out = dst.at(0, i);
		for (int32_t j = 0; j < dst.width; ++j, out += 4)
		{
			const EighthStep col = locate(j, src.width, dst.width);
			if (smooth)
				blendFour(out, src, col, row);
			else
				copyNearest(out, src, col.whole, row.whole);
		}
	}
}

} // namespace perspective
