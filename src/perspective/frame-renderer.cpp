/*
** frame-renderer.cpp
**
** render_hm7, terrain side: frame setup, the near-to-far row sweep that
** raises one terrain column per visited screen column and sample, and the
** final sky pass. See frame-pass.h for the overall structure.
*/

#include "frame-pass.h"
#include "perspective-math.h"

#include <algorithm>
#include <cstring>
#include <limits>

namespace perspective
{

const size_t FrameRenderer::kMaxBillboards;

int32_t FrameRenderer::render(const FrameSetup &setup)
{
	FramePass pass(*this, setup);
	return pass.run();
}

namespace
{

bool hasEveryInput(const FrameSetup &s)
{
	return s.target.present() && s.projection.present() && s.rowData.present() &&
	       s.heights.present() && s.atlas.present() && s.cells.present() &&
	       s.wallAtlas.present();
}

int32_t saturate(int64_t v)
{
	if (v > std::numeric_limits<int32_t>::max())
		return std::numeric_limits<int32_t>::max();
	if (v < std::numeric_limits<int32_t>::min())
		return std::numeric_limits<int32_t>::min();
	return static_cast<int32_t>(v);
}

} // namespace

FramePass::FramePass(FrameRenderer &owner, const FrameSetup &s)
	: owner_(owner), s_(s), atlas_(s.atlas, clampLayerCount(s.layers))
{
	width_ = s.target.width;
	height_ = s.target.height;
	layers_ = clampLayerCount(s.layers);
	entriesPerCell_ = layers_ + 1;
	mapWidth_ = 32 * (s.cells.xs / entriesPerCell_);
	mapHeight_ = 32 * s.cells.ys;

	columnBegin_ = s.firstColumn;
	columnEnd_ = s.endColumn > 0 ? s.endColumn : width_;
	topRow_ = s.firstRow;
	drawEnd_ = s.endRow > 0 ? s.endRow : height_;
	writeEnd_ = std::min(drawEnd_, height_);

	/* With extended rows the projection table holds a second screen of rows
	 * below the visible one, so that the image can be shifted up. */
	const int64_t nearExclusive = s.extendedRows
		? 2 * static_cast<int64_t>(drawEnd_) - topRow_
		: drawEnd_;
	nearRow_ = saturate(nearExclusive - 1);
	farRow_ = std::max(s.horizonRow, topRow_);
	referenceRow_ = s.extendedRows ? s.projection.ys / 2 : s.projection.ys;
	shift_ = s.screenShift;
	scrollX_ = wrap::tagged(s.scrollX);
	scrollY_ = wrap::tagged(s.scrollY);

	switch (s.columnFilter)
	{
	case 1: /* even columns only */
		columnParity_ = 0;
		columnStep_ = 2;
		break;
	case 2: /* odd columns only */
		columnParity_ = 1;
		columnStep_ = 2;
		break;
	default:
		columnParity_ = 0;
		columnStep_ = 1;
		break;
	}

	/* Columns left of the image have nowhere to draw and no projection
	 * data; the sweep starts at the first visited column inside it. */
	int64_t first = static_cast<int64_t>(columnBegin_) + columnParity_;
	if (first < 0)
		first += ((-first + columnStep_ - 1) / columnStep_) * columnStep_;
	sweepFirst_ = saturate(first);
	sweepEnd_ = std::min(columnEnd_, width_);

	reliefFar_ = reliefAt(farRow_);
	reliefNear_ = reliefAt(nearRow_);
	depthFar_ = depthAt(farRow_);
	depthNear_ = depthAt(nearRow_);

	rowMapX_ = nullptr;
	rowMapY_ = nullptr;
	heightsCoverMap_ = s.heights.xs / 2 >= mapWidth_ && s.heights.ys >= mapHeight_;

	cameraLift_ = 0;
	nextBillboard_ = 0;
	billboardCount_ = s.billboards
		? std::min(s.billboardCount, FrameRenderer::kMaxBillboards)
		: 0;
}

int32_t FramePass::run()
{
	if (!hasEveryInput(s_))
		return 0;

	prepareInk();
	releaseEarlyBillboards();

	/* Rows without projection data have nothing to show. */
	const int32_t sweepTop = std::min(nearRow_, s_.projection.ys - 1);
	const int32_t sweepBottom = std::max(farRow_, 0);
	for (int32_t y = sweepTop; y >= sweepBottom; --y)
		sweepRow(y);

	skyPass();
	return cameraLift_;
}

void FramePass::prepareInk()
{
	const size_t pixels = static_cast<size_t>(width_) * static_cast<size_t>(height_);
	std::vector<int32_t> &rows = owner_.inkRows_;
	if (owner_.inkWidth_ != width_ || owner_.inkHeight_ != height_ ||
	    owner_.ink_.size() != pixels || rows.size() != static_cast<size_t>(height_))
	{
		owner_.ink_.assign(pixels, FrameRenderer::Ink());
		rows.assign(static_cast<size_t>(height_), 0);
		owner_.inkWidth_ = width_;
		owner_.inkHeight_ = height_;
	}
	else
	{
		/* The per-row counts are exact, so only rows where the previous
		 * frame left unresolved ink need clearing. */
		for (size_t row = 0; row < rows.size(); ++row)
		{
			if (rows[row] == 0)
				continue;
			std::memset(&owner_.ink_[row * static_cast<size_t>(width_)], 0,
			            static_cast<size_t>(width_) * sizeof(FrameRenderer::Ink));
			rows[row] = 0;
		}
	}

	/* Every column starts resolved from the row just below the screen. */
	owner_.frontier_.assign(static_cast<size_t>(width_), wrap::add(referenceRow_, shift_));
}

/* ---- Row coefficients ---------------------------------------------------- */

RowLight FramePass::rowLightAt(int32_t row) const
{
	RowLight light;
	const ImageView &data = s_.rowData;
	if (row < 0 || row >= data.width)
		return light;

	const uint8_t *fog = data.at(row, 0);
	light.fog[0] = fog[0];
	light.fog[1] = fog[1];
	light.fog[2] = fog[2];
	light.fogAdds = fog[3] != 0;
	if (data.height >= 2)
	{
		const uint8_t *coeff = data.at(row, 1);
		light.relief = (coeff[0] << 8) | coeff[1];
		light.depth = (coeff[2] << 8) | coeff[3];
	}
	return light;
}

int32_t FramePass::reliefAt(int32_t row) const
{
	const ImageView &data = s_.rowData;
	if (row < 0 || row >= data.width || data.height < 2)
		return 0;
	const uint8_t *coeff = data.at(row, 1);
	return (coeff[0] << 8) | coeff[1];
}

int32_t FramePass::depthAt(int32_t row) const
{
	const ImageView &data = s_.rowData;
	if (row < 0 || row >= data.width || data.height < 2)
		return 0;
	const uint8_t *coeff = data.at(row, 1);
	return (coeff[2] << 8) | coeff[3];
}

/* Linear extension of a row coefficient beyond the computed rows, through
 * its values on the farthest and the nearest row of the sweep. */
int32_t FramePass::extrapolate(int32_t far, int32_t near, int32_t row) const
{
	const int32_t span = wrap::sub(nearRow_, farRow_);
	return wrap::add(far, wrap::quot(wrap::mul(wrap::sub(near, far), wrap::sub(row, farRow_)), span));
}

namespace
{

/* Distance fog of the row, then the light/shadow adjustment where it
 * applies (top faces and bare relief, never tile walls). */
void fogged(const uint8_t *rgb, const RowLight &light, int32_t shade, int32_t out[3])
{
	for (int k = 0; k < 3; ++k)
	{
		int32_t c = rgb[k];
		if (light.fogAdds)
		{
			c += light.fog[k];
			c = shade != 0 ? clampByte(c + shade) : std::min(c, int32_t(255));
		}
		else
		{
			c = clampByte(c - light.fog[k] + shade);
		}
		out[k] = c;
	}
}

} // namespace

/* ---- Row sweep ------------------------------------------------------------ */

void FramePass::sweepRow(int32_t y)
{
	const int32_t screenRow = wrap::add(y, shift_);
	const RowLight light = rowLightAt(y);
	const bool cameraRow = wrap::add(y, 1) == referenceRow_;
	std::vector<int32_t> &frontier = owner_.frontier_;

	const TableView &projection = s_.projection;
	rowMapX_ = nullptr;
	rowMapY_ = nullptr;
	if (y >= 0 && y < projection.ys)
	{
		rowMapX_ = projection.cells + static_cast<int64_t>(projection.xs) * y;
		if (projection.zs > 1)
			rowMapY_ = rowMapX_ + static_cast<int64_t>(projection.xs) * projection.ys;
	}

	for (int32_t x = sweepFirst_; x < sweepEnd_; x += columnStep_)
	{
		GroundSample sample;
		if (!sampleMap(x, sample))
		{
			leaveOffMap(x, screenRow);
			continue;
		}

		/* Projected height of the sample, clipped at the top of the view;
		 * the clipped part is remembered so that wall textures stay put. */
		const int32_t raised = wrap::floorShift(wrap::mul(sample.totalHeight, light.relief), 15);
		const int32_t room = wrap::sub(screenRow, topRow_);
		int32_t excess = 0;
		int32_t height = raised;
		if (raised > room)
		{
			excess = wrap::sub(raised, room);
			height = room;
		}
		const int32_t top = wrap::sub(screenRow, height);

		bool fetched = false;
		if (cameraRow)
		{
			/* The camera follows either the whole column or only the ground
			 * relief under the tile layers. */
			int32_t candidate = height;
			if (s_.cameraMode <= 1)
			{
				fetchTexel(sample);
				fetched = true;
				candidate = wrap::sub(height, layerRowsTotal(sample, light.relief));
			}
			cameraLift_ = std::max(cameraLift_, candidate);
		}

		if (nextBillboard_ < billboardCount_)
			releaseInline(x, y);

		/* Nearer terrain already owns every row from `top` down. */
		int32_t &resolved = frontier[static_cast<size_t>(x)];
		if (resolved <= top)
			continue;
		if (!fetched)
			fetchTexel(sample);

		/* Most samples of open ground only uncover their top face, one row
		 * with no sprite ink waiting on it: paint it here. */
		if (top >= 0 && resolved == top + 1 && top < writeEnd_ &&
		    owner_.inkRows_[static_cast<size_t>(top)] == 0)
		{
			int32_t c[3];
			fogged(sample.colour, light, sample.shade, c);
			uint8_t *px = s_.target.at(x, top);
			px[0] = static_cast<uint8_t>(c[0]);
			px[1] = static_cast<uint8_t>(c[1]);
			px[2] = static_cast<uint8_t>(c[2]);
			px[3] = sample.alpha;
			resolved = top;
			if (screenRow >= 0 && screenRow < writeEnd_)
			{
				FrameRenderer::Ink *ink = inkIfAny(x, screenRow);
				if (ink)
					consumeInk(*ink, screenRow);
			}
			continue;
		}

		raiseColumn(x, y, screenRow, sample, top, excess, light);
	}
}

namespace
{

/* Stand-in for the layer heights of a sample outside the atlas. */
const uint8_t kNoLayers[kMaxLayerCount] = {};

} // namespace

inline bool FramePass::sampleMap(int32_t x, GroundSample &sample) const
{
	if (mapWidth_ <= 0 || mapHeight_ <= 0)
		return false;

	int32_t mapX = scrollX_;
	int32_t mapY = scrollY_;
	if (rowMapX_ && x < s_.projection.xs)
	{
		mapX = wrap::add(mapX, rowMapX_[x]);
		if (rowMapY_)
			mapY = wrap::add(mapY, rowMapY_[x]);
	}

	if (static_cast<uint32_t>(mapX) >= static_cast<uint32_t>(mapWidth_))
	{
		if (!s_.wrapX)
			return false;
		mapX = wrap::floorMod(mapX, mapWidth_);
	}
	if (static_cast<uint32_t>(mapY) >= static_cast<uint32_t>(mapHeight_))
	{
		if (!s_.wrapY)
			return false;
		mapY = wrap::floorMod(mapY, mapHeight_);
	}

	sample.u = mapX & 31;
	sample.v = mapY & 31;

	/* Inside the map, the whole cell entry lies inside the cells table by
	 * construction of mapWidth_ and mapHeight_. */
	const TableView &cells = s_.cells;
	sample.cellEntries = cells.cells + static_cast<int64_t>(cells.xs) * (mapY >> 5) +
	                     entriesPerCell_ * (mapX >> 5);

	const TableView &heights = s_.heights;
	const int64_t at = 2 * static_cast<int64_t>(mapX) + static_cast<int64_t>(heights.xs) * mapY;
	if (heightsCoverMap_)
	{
		sample.totalHeight = heights.cells[at];
		sample.shade = heights.cells[at + 1];
	}
	else
	{
		const bool rowInside = mapY < heights.ys;
		sample.totalHeight = (rowInside && 2 * mapX < heights.xs) ? heights.cells[at] : 0;
		sample.shade = (rowInside && 2 * mapX + 1 < heights.xs) ? heights.cells[at + 1] : 0;
	}
	return true;
}

void FramePass::fetchTexel(GroundSample &sample) const
{
	const int32_t slot = sample.cellEntries[0];
	const uint8_t *texel = atlas_.texel(TileAtlas::slotLeft(slot) + sample.u,
	                                    TileAtlas::slotTop(slot) + sample.v);
	if (texel)
	{
		sample.colour[0] = texel[0];
		sample.colour[1] = texel[1];
		sample.colour[2] = texel[2];
		sample.alpha = texel[3];
		sample.layerHeight = &TileAtlas::meta(texel, 0);
	}
	else
	{
		sample.colour[0] = sample.colour[1] = sample.colour[2] = 0;
		sample.alpha = 0;
		sample.layerHeight = kNoLayers;
	}
}

/* Screen rows covered by the tile layers of a sample: each layer of h
 * eighths spans floor(h * relief / 32768) rows. */
int32_t FramePass::layerRowsTotal(const GroundSample &sample, int32_t relief) const
{
	int32_t total = 0;
	for (int32_t layer = 0; layer < layers_; ++layer)
		total += (sample.layerHeight[layer] * relief) >> 15;
	return total;
}

/* Splits the wall part of a column (depths 1, 2, ... below the top face)
 * into one span per visible tile layer, top layer first. Depths past the
 * last span belong to the ground relief under the layers. */
int32_t FramePass::planWalls(const GroundSample &sample, int32_t relief, WallSpan *spans) const
{
	int32_t bands[kMaxLayerCount];
	int32_t total = 0;
	for (int32_t layer = 0; layer < layers_; ++layer)
	{
		bands[layer] = (sample.layerHeight[layer] * relief) >> 15;
		total += bands[layer];
	}

	const ImageView &walls = s_.wallAtlas;
	int32_t count = 0;
	auto addSpan = [&](int32_t layer, int32_t above, int32_t lastDepth) {
		WallSpan &span = spans[count++];
		span.lastDepth = lastDepth;
		span.above = above;
		span.band = bands[layer];
		span.texRows = sample.layerHeight[layer] >> 3;

		/* The wall entry of the layer selects a 32-row band of the wall
		 * atlas; the face code at (u, v) picks the strip and whether the
		 * strip runs along u (codes 32 and 96) or v. */
		const int64_t bandTop = static_cast<int64_t>(sample.cellEntries[layer + 1]) * 32;
		int32_t code = 0;
		const int64_t codeRow = bandTop + sample.v;
		if (codeRow >= 0 && codeRow < walls.height && sample.u < walls.width)
			code = walls.at(sample.u, static_cast<int32_t>(codeRow))[0];
		const int64_t faceRow = bandTop + ((code == 32 || code == 96) ? sample.u : sample.v);
		span.faceColumn = code;
		span.faceRow = (faceRow >= 0 && faceRow < walls.height)
			? walls.at(0, static_cast<int32_t>(faceRow))
			: nullptr;
	};

	if (s_.stacking == WallStacking::FromTop)
	{
		/* Each layer owns its own band, the top layer highest. */
		int32_t above = 0;
		for (int32_t layer = layers_ - 1; layer >= 0; --layer)
		{
			if (bands[layer] > 0)
				addSpan(layer, above, above + bands[layer]);
			above += bands[layer];
		}
	}
	else if (total > 0)
	{
		/* Bands counted from the base: the top layer reaches down to the
		 * base of all layers and therefore covers every wall row. */
		addSpan(layers_ - 1, 0, total);
	}
	return count;
}

void FramePass::leaveOffMap(int32_t x, int32_t screenRow)
{
	int32_t &frontier = owner_.frontier_[static_cast<size_t>(x)];
	if (screenRow >= frontier)
		return;
	if (screenRow >= 0 && screenRow < writeEnd_)
	{
		if (owner_.inkRows_[static_cast<size_t>(screenRow)] == 0)
			s_.target.at(x, screenRow)[3] = 0;
		else
			resolveAlone(x, screenRow);
	}
	frontier = screenRow;
}


void FramePass::raiseColumn(int32_t x, int32_t y, int32_t screenRow, const GroundSample &sample,
                            int32_t top, int32_t excess, const RowLight &light)
{
	int32_t &frontier = owner_.frontier_[static_cast<size_t>(x)];
	const int32_t stop = std::min(frontier, writeEnd_);
	const int32_t first = std::max(top, int32_t(0));
	const ImageView &target = s_.target;
	const ImageView &walls = s_.wallAtlas;

	/* Walls cut by the bottom edge would show a slice of their texture;
	 * the nearest row draws them black instead. */
	const bool blackOutWalls = y == nearRow_ && !s_.keepLastRow;

	/* The two colours that do not depend on the depth in the column. */
	int32_t exposed[3]; /* top face and bare relief: fog and shade */
	int32_t sheltered[3]; /* untextured wall: fog only */
	fogged(sample.colour, light, sample.shade, exposed);
	fogged(sample.colour, light, 0, sheltered);

	WallSpan spans[kMaxLayerCount];
	int32_t spanCount = -1; /* planned on the first wall row */
	int32_t span = 0;

	uint8_t *px = first < stop ? target.at(x, first) : nullptr;
	for (int32_t row = first; row < stop; ++row, px += target.pitch)
	{
		const int32_t depthInColumn = row - top;
		FrameRenderer::Ink *ink = inkIfAny(x, row);

		/* An opaque sprite standing nearer than this terrain hides it. */
		if (ink && ink->blend == 0 && ink->opacity == 255 && ink->foot >= screenRow)
		{
			px[0] = ink->rgb[0];
			px[1] = ink->rgb[1];
			px[2] = ink->rgb[2];
			px[3] = 255;
			consumeInk(*ink, row);
			continue;
		}

		if (depthInColumn > 0 && blackOutWalls)
		{
			px[0] = px[1] = px[2] = 0;
			px[3] = 255;
			if (ink)
				consumeInk(*ink, row);
			continue;
		}

		int32_t c[3] = {exposed[0], exposed[1], exposed[2]};
		if (depthInColumn > 0)
		{
			if (spanCount < 0)
				spanCount = planWalls(sample, light.relief, spans);
			while (span < spanCount && depthInColumn > spans[span].lastDepth)
				++span;
			if (span < spanCount)
			{
				const WallSpan &w = spans[span];
				int32_t textureRow = 0;
				if (w.band != 0)
					textureRow = 31 - w.texRows +
					             wrap::quot(wrap::mul(wrap::sub(wrap::add(depthInColumn, excess), w.above),
					                                  w.texRows),
					                        w.band);
				const int64_t column = static_cast<int64_t>(w.faceColumn) + textureRow;
				const uint8_t *texture = (w.faceRow && column >= 0 && column < walls.width)
					? w.faceRow + column * 4
					: nullptr;
				if (texture && texture[3] != 0)
					fogged(texture, light, 0, c);
				else
				{
					c[0] = sheltered[0];
					c[1] = sheltered[1];
					c[2] = sheltered[2];
				}
			}
		}

		/* A translucent or blended sprite in front mixes over the terrain;
		 * one behind it (foot above this row) is simply covered. */
		if (ink)
		{
			if (ink->foot >= screenRow)
				for (int k = 0; k < 3; ++k)
					c[k] = mixInk(c[k], ink->rgb[k], ink->opacity, ink->blend);
			consumeInk(*ink, row);
		}

		px[0] = toByte(c[0]);
		px[1] = toByte(c[1]);
		px[2] = toByte(c[2]);
		px[3] = sample.alpha;
	}

	frontier = top;
	if (screenRow >= 0 && screenRow < writeEnd_)
	{
		FrameRenderer::Ink *ink = inkIfAny(x, screenRow);
		if (ink)
			consumeInk(*ink, screenRow);
	}
}

/* ---- Sky pass ------------------------------------------------------------- */

void FramePass::resolveAlone(int32_t x, int32_t row)
{
	uint8_t *px = s_.target.at(x, row);
	FrameRenderer::Ink *ink = inkIfAny(x, row);
	if (!ink)
	{
		px[3] = 0;
		return;
	}

	/* No terrain behind: the ink is drawn on its own, at its opacity. */
	for (int k = 0; k < 3; ++k)
	{
		if (ink->blend == 0 && ink->opacity == 255)
			px[k] = ink->rgb[k];
		else if (ink->blend == 2)
			px[k] = 0;
		else
			px[k] = static_cast<uint8_t>((ink->rgb[k] * ink->opacity) >> 8);
	}
	px[3] = ink->opacity;
	consumeInk(*ink, row);
}

void FramePass::skyPass()
{
	/* Row by row rather than down each column: every pixel is resolved on
	 * its own, so the order does not matter, and rows are cache friendly. */
	const std::vector<int32_t> &frontier = owner_.frontier_;
	int32_t lowest = 0;
	for (int32_t x = sweepFirst_; x < sweepEnd_; x += columnStep_)
		lowest = std::max(lowest, std::min(frontier[static_cast<size_t>(x)], writeEnd_));

	for (int32_t row = std::max(topRow_, int32_t(0)); row < lowest; ++row)
	{
		const bool inked = owner_.inkRows_[static_cast<size_t>(row)] != 0;
		uint8_t *line = s_.target.at(0, row);
		for (int32_t x = sweepFirst_; x < sweepEnd_; x += columnStep_)
		{
			if (row >= frontier[static_cast<size_t>(x)])
				continue;
			if (inked)
				resolveAlone(x, row);
			else
				line[static_cast<ptrdiff_t>(x) * 4 + 3] = 0;
		}
	}
}

} // namespace perspective
