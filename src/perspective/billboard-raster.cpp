/*
** billboard-raster.cpp
**
** render_hm7, sprite side. Billboards are consumed strictly in list order
** (nearest first): the current one is released either before the sweep,
** when its base lies on or below the nearest row, or during the sweep at
** the first on-map sample of a row at or above its base and at or right of
** its left anchor. A released billboard is rasterised column by column
** into the ink layer, scaled by the depth of its base, and the terrain
** decides later which of its pixels show.
*/

#include "frame-pass.h"
#include "perspective-math.h"

#include <algorithm>

namespace perspective
{

Billboard centredBillboard(int32_t centreX, int32_t footRow, const ImageView &image,
                           int32_t lift, int32_t blend)
{
	const int32_t half = image.width / 2;
	Billboard b;
	b.leftX = wrap::sub(centreX, half);
	b.rightX = wrap::add(centreX, half);
	b.leftRow = footRow;
	b.rightRow = footRow;
	b.swapEnds = false;
	b.image = image;
	b.lift = lift;
	b.blend = blend;
	b.frameWidth = image.width;
	b.frameLeft = 0;
	return b;
}

void FramePass::releaseEarlyBillboards()
{
	const int32_t y = nearRow_;
	while (nextBillboard_ < billboardCount_)
	{
		const Billboard &b = s_.billboards[nextBillboard_];
		if (y > b.leftRow)
			break;

		/* Start on a column of the parity the sweep visits (also when every
		 * column is visited), then keep inside the drawable columns. */
		int32_t start = (b.leftX & 1) == columnParity_ ? b.leftX : wrap::add(b.leftX, 1);
		if (start >= columnEnd_)
			start = columnEnd_ - 1;
		if (start < columnBegin_)
			start = wrap::add(columnBegin_, columnParity_);

		rasterizeBillboard(b, y, start, true);
		++nextBillboard_;
	}
}

void FramePass::releaseInline(int32_t x, int32_t y)
{
	if (nextBillboard_ >= billboardCount_)
		return;
	const Billboard &b = s_.billboards[nextBillboard_];
	if (y > b.leftRow || x < b.leftX)
		return;
	/* Released late, the billboard loses the columns left of x. */
	if (x < b.rightX)
		rasterizeBillboard(b, y, x, false);
	++nextBillboard_;
}

void FramePass::rasterizeBillboard(const Billboard &b, int32_t y, int32_t startX, bool early)
{
	const int32_t span = wrap::sub(b.rightX, b.leftX);
	if (span == 0 || !b.image.present())
		return;

	/* Slope of the base line in 1/128 rows per column. */
	const int32_t slope = wrap::quot(wrap::mul(wrap::sub(b.leftRow, b.rightRow), 128), span);
	const int32_t imageHeight = b.image.height;
	const int32_t screenRow = wrap::add(y, shift_);
	const bool nearest = y == nearRow_;

	/* Horizontal scale at both ends of the base line. Rows outside the
	 * computed range are extrapolated from the nearest and farthest ones. */
	int32_t scaleLeft;
	int32_t scaleRight;
	if (b.leftRow > nearRow_)
	{
		scaleLeft = extrapolate(reliefFar_, reliefNear_, b.leftRow);
		scaleRight = (b.rightRow < 0 || b.rightRow > nearRow_)
			? extrapolate(reliefFar_, reliefNear_, b.rightRow)
			: reliefAt(b.rightRow);
	}
	else
	{
		scaleLeft = reliefAt(b.leftRow);
		scaleRight = b.rightRow < 0
			? extrapolate(reliefFar_, reliefNear_, b.rightRow)
			: reliefAt(b.rightRow);
	}
	if (scaleLeft == 0)
		scaleLeft = 1;
	if (scaleRight == 0)
		scaleRight = 1;

	const int32_t end = std::min(std::min(b.rightX, columnEnd_), width_);
	int64_t first = startX;
	if (first < 0)
		first += ((-first + columnStep_ - 1) / columnStep_) * columnStep_;

	for (int64_t wide = first; wide < end; wide += columnStep_)
	{
		const int32_t x = static_cast<int32_t>(wide);
		const int32_t fromLeft = wrap::sub(x, b.leftX);
		const int32_t fromRight = wrap::sub(wrap::sub(b.rightX, 1), x);
		const int32_t nearEnd = b.swapEnds ? fromRight : fromLeft;
		const int32_t farEnd = b.swapEnds ? fromLeft : fromRight;

		/* 1. Base row of this column. */
		const int32_t base = wrap::sub(b.leftRow, wrap::floorShift(wrap::mul(nearEnd, slope), 7));
		if (wrap::add(base, shift_) < topRow_)
			continue;

		/* 2-3. Image column: perspective-correct interpolation between the
		 * two ends of the frame. */
		const int32_t weightLeft = wrap::quot(wrap::mul(nearEnd, 4096), scaleLeft);
		const int32_t weightRight = wrap::quot(wrap::mul(farEnd, 4096), scaleRight);
		const int32_t total = wrap::add(weightLeft, weightRight);
		if (total == 0)
			continue;
		const int32_t share = b.swapEnds ? weightRight : weightLeft;
		const int32_t column = wrap::add(b.frameLeft, wrap::quot(wrap::mul(b.frameWidth, share), total));
		if (column < 0 || column >= b.image.width)
			continue;

		/* 4. Vertical scale and fog come from the base row; a base below
		 * the swept rows is extrapolated and gets no fog. */
		const int32_t below = wrap::sub(y, base);
		int32_t depth;
		int32_t footOffset;
		RowLight baseLight;
		const RowLight *fog = nullptr;
		if (below >= 0)
		{
			if (base < 0 || base >= s_.rowData.width)
				continue;
			baseLight = rowLightAt(base);
			depth = baseLight.depth;
			fog = &baseLight;
			footOffset = below;
		}
		else
		{
			depth = extrapolate(depthFar_, depthNear_, base);
			footOffset = 0;
		}

		/* 5. Lift above the ground. */
		const int32_t offset = wrap::add(below, wrap::floorShift(wrap::mul(b.lift, depth), 15));
		const int32_t visibleBase = std::max(offset, int32_t(0));
		if (wrap::sub(screenRow, offset) < topRow_)
			continue;

		/* 6. Height on screen, clipped at the top of the view. */
		const int32_t tall = wrap::floorShift(wrap::mul(imageHeight, depth), 12);
		if (tall < 2)
			continue;
		const int32_t visibleTop = wrap::sub(wrap::sub(screenRow, tall), offset) < topRow_
			? wrap::sub(screenRow, topRow_)
			: wrap::add(tall, offset);

		/* 7. Walk down the column, sampling the image in 1/1024 steps, until
		 * the rows already owned by nearer terrain. */
		const int32_t step = wrap::quot(wrap::mul(imageHeight - 1, 1024), tall - 1);
		const int32_t limit = nearest ? wrap::add(referenceRow_, shift_)
		                              : owner_.frontier_[static_cast<size_t>(x)];
		int32_t h = std::min(wrap::sub(visibleTop, 1), screenRow);
		for (; h >= visibleBase; --h)
		{
			const int32_t row = wrap::sub(screenRow, h);
			if (row > limit || row > drawEnd_ - 1 || row >= height_)
				break;
			const int32_t imageRow = wrap::sub(imageHeight - 1,
				wrap::floorShift(wrap::mul(wrap::sub(h, offset), step), 10));
			if (imageRow < 0 || imageRow >= imageHeight || row < 0)
				continue;
			const uint8_t *src = b.image.at(column, imageRow);
			if (src[3] == 0)
				continue;
			deposit(x, row, src, fog, early, screenRow, visibleBase, footOffset, b.blend);
		}
	}
}

void FramePass::deposit(int32_t x, int32_t row, const uint8_t *src, const RowLight *fog,
                        bool early, int32_t screenRow, int32_t visibleBase,
                        int32_t footOffset, int32_t blend)
{
	int32_t c[3] = {src[0], src[1], src[2]};
	if (fog)
	{
		for (int k = 0; k < 3; ++k)
			c[k] = fog->fogAdds ? std::min(c[k] + fog->fog[k], int32_t(255))
			                    : c[k] - fog->fog[k];
	}
	int32_t alpha = src[3];
	const int32_t mode = (blend == 1 || blend == 2) ? blend : 0;

	FrameRenderer::Ink &ink = inkAt(x, row);
	const int32_t reach = wrap::sub(screenRow, visibleBase);
	if (ink.used)
	{
		/* Ink already here belongs to a nearer billboard. An opaque one
		 * hides this pixel, unless (during the sweep) this billboard stands
		 * clearly in front of it. */
		if (ink.blend == 0 && ink.opacity == 255 && (early || ink.foot + 2 >= reach))
			return;
		/* Otherwise blend this pixel underneath it. */
		if (mode != 0 || alpha < 255 || ink.foot >= reach)
		{
			for (int k = 0; k < 3; ++k)
				c[k] = mixInk(c[k], ink.rgb[k], ink.opacity, ink.blend);
			alpha = 255 - ((255 - alpha) * (255 - ink.opacity)) / 255;
		}
	}

	if (!ink.used)
		++owner_.inkRows_[static_cast<size_t>(row)];
	ink.used = 1;
	ink.blend = static_cast<uint8_t>(mode);
	ink.opacity = toByte(alpha);
	ink.rgb[0] = toByte(c[0]);
	ink.rgb[1] = toByte(c[1]);
	ink.rgb[2] = toByte(c[2]);
	ink.foot = static_cast<int16_t>(std::min(std::max(wrap::sub(screenRow, footOffset), int32_t(0)),
	                                         int32_t(510)));

}

} // namespace perspective
