/*
** terrain-relief.cpp
**
** Map preparation, part 2: the height table.
**
** Layout of the table (xsize = 2 * map width, zsize = 1), part of the
** contract because game scripts may read it back:
**  - rows 0 .. map height - 1 ("region A"): at (2x, y) the full height of
**    map pixel (x, y) in eighths of a pixel, at (2x + 1, y) its light/shadow
**    adjustment;
**  - from flat index 2 * map width * map height on ("region B"): one value
**    per map pixel, the height a character can stand on (shrub layers and
**    everything above them excluded).
*/

#include "perspective-core.h"
#include "perspective-math.h"
#include "atlas-layout.h"

#include <algorithm>
#include <vector>

namespace perspective
{

namespace
{

/* Position of a map coordinate on the stretched relief pattern, in tenths
 * of a pattern pixel. */
struct PatternStep
{
	int32_t cell;     /* pattern pixel */
	int32_t fraction; /* 0..9 towards the next one */
};

PatternStep patternStep(int32_t mapCoord, int32_t patternSize, int32_t mapSize)
{
	const int64_t tenths = static_cast<int64_t>(mapCoord) * patternSize * 10 / mapSize;
	PatternStep step;
	step.cell = static_cast<int32_t>(tenths / 10);
	step.fraction = static_cast<int32_t>(tenths - static_cast<int64_t>(step.cell) * 10);
	return step;
}

/* Ground height from the pattern: bilinear in tenths, except on the last
 * pattern row/column, which is simply repeated. */
int32_t groundHeight(const ImageView &pattern, PatternStep sx, PatternStep sy)
{
	const auto value = [&](int32_t x, int32_t y) -> int32_t {
		return pattern.at(x, y)[0];
	};
	const bool lastColumn = sx.cell >= pattern.width - 1;
	const bool lastRow = sy.cell >= pattern.height - 1;
	const int32_t fx = sx.fraction;
	const int32_t fy = sy.fraction;

	if (!lastRow && !lastColumn)
		return ((10 - fx) * (10 - fy) * value(sx.cell, sy.cell) +
		        fx * (10 - fy) * value(sx.cell + 1, sy.cell) +
		        (10 - fx) * fy * value(sx.cell, sy.cell + 1) +
		        fx * fy * value(sx.cell + 1, sy.cell + 1)) / 100;
	if (!lastRow)
		return ((10 - fy) * value(sx.cell, sy.cell) +
		        fy * value(sx.cell, sy.cell + 1)) / 10;
	if (!lastColumn)
		return ((10 - fx) * value(sx.cell, sy.cell) +
		        fx * value(sx.cell + 1, sy.cell)) / 10;
	return value(sx.cell, sy.cell);
}

} // namespace

void bakeHeightField(const TableView &heights, const ImageView &pattern,
                     const ImageView &atlasImage, const TableView &cells,
                     int32_t layers)
{
	if (!heights.present() || !pattern.present() || !atlasImage.present() ||
	    !cells.present())
		return;

	layers = clampLayerCount(layers);
	const TileAtlas atlas(atlasImage, layers);
	const int32_t entriesPerCell = layers + 1;
	const int32_t mapWidth = 32 * (cells.xs / entriesPerCell);
	const int32_t mapHeight = 32 * cells.ys;
	if (mapWidth <= 0 || mapHeight <= 0)
		return;

	const int64_t standOffset = 2 * static_cast<int64_t>(mapWidth) * mapHeight;
	const int64_t tableCells = heights.cellCount();

	std::vector<PatternStep> columnSteps(static_cast<size_t>(mapWidth));
	for (int32_t x = 0; x < mapWidth; ++x)
		columnSteps[static_cast<size_t>(x)] = patternStep(x, pattern.width, mapWidth);

	for (int32_t y = 0; y < mapHeight; ++y)
	{
		const PatternStep rowStep = patternStep(y, pattern.height, mapHeight);
		for (int32_t x = 0; x < mapWidth; ++x)
		{
			const int32_t ground = groundHeight(pattern, columnSteps[static_cast<size_t>(x)], rowStep);

			const int32_t slot = cells.read(entriesPerCell * (x >> 5), y >> 5, 0);
			const uint8_t *texel = atlas.texel(TileAtlas::slotLeft(slot) + (x & 31),
			                                   TileAtlas::slotTop(slot) + (y & 31));
			int32_t standable = 0;
			int32_t total = 0;
			if (texel)
			{
				const int32_t shrub = std::min<int32_t>(TileAtlas::meta(texel, layers), layers);
				for (int32_t layer = 0; layer < layers; ++layer)
				{
					const int32_t h = TileAtlas::meta(texel, layer);
					total += h;
					if (layer < shrub)
						standable += h;
				}
			}

			heights.write(2 * x, y, 0, ground + total);
			const int64_t standIndex = standOffset + static_cast<int64_t>(y) * mapWidth + x;
			if (standIndex < tableCells)
				heights.cells[standIndex] = static_cast<int16_t>(ground + standable);
		}
	}
}

/* ---- Light and shadow ----------------------------------------------------- */

int32_t stepGlow(int32_t runLength)
{
	if (runLength <= 0)
		return 0;
	/* round(270 / (5k + 1)) = round(54 / (k + 0.2)): +45 next to the step,
	 * then an inverse-distance fade that reaches +1 at fifty pixels. */
	const int32_t denominator = 5 * runLength + 1;
	return (2 * 270 + denominator) / (2 * denominator);
}

namespace
{

const int32_t kCastShadow = -50;
const int32_t kLongestRun = 50;

/* Walks one row of region A from left to right. Heights are compared in
 * whole map pixels; a step of exactly one pixel lights the ground before it
 * (or, on a staircase going down, darkens it), a drop of more than one
 * pixel casts a 45-degree shadow as long as the ledge is high. */
class RowLighting
{
public:
	RowLighting(int16_t *row, int32_t columns) : row_(row), columns_(columns) {}

	void run()
	{
		if (columns_ <= 0)
			return;

		int32_t reference = heightAt(0);
		int32_t run = 1;          /* columns since the current level began */
		int32_t shadowTop = 0;    /* height of the ray of a cast shadow */
		bool descending = false;  /* inside a one-pixel staircase down */

		for (int32_t x = 1; x < columns_; ++x)
		{
			++run;
			const int32_t h = heightAt(x);

			if (shadowTop > 0)
			{
				--shadowTop;
				if (h < shadowTop)
				{
					adjust(x, kCastShadow);
					continue;
				}
				shadowTop = 0;
				reference = h;
				run = 1;
			}

			if (h > reference)
			{
				const int32_t rise = h - reference;
				if (rise > 1)
				{
					if (descending)
						darkenLevel(x, run);
				}
				else if (!descending)
				{
					/* Light the end of the level that leads up the step. */
					const int32_t span = std::min(run, kLongestRun + 1) - 1;
					adjustSpan(x - span, span, stepGlow(span));
				}
				descending = false;
				reference = h;
				run = 1;
			}
			else if (h < reference)
			{
				if (descending)
					darkenLevel(x, run);
				if (reference - h > 1)
				{
					shadowTop = reference;
					adjust(x, kCastShadow);
				}
				else
				{
					descending = true;
				}
				reference = h;
				run = 1;
			}
		}
	}

private:
	int32_t heightAt(int32_t x) const
	{
		return wrap::floorShift(row_[2 * x], 3);
	}

	void adjust(int32_t x, int32_t value)
	{
		row_[2 * x + 1] = static_cast<int16_t>(value);
	}

	void adjustSpan(int32_t first, int32_t count, int32_t value)
	{
		for (int32_t k = 0; k < count; ++k)
			adjust(first + k, value);
	}

	/* Darkens the start of the level that ended at column x. */
	void darkenLevel(int32_t x, int32_t run)
	{
		const int32_t span = std::min(run - 1, kLongestRun);
		adjustSpan(x - run + 1, span, -stepGlow(span));
	}

	int16_t *row_;
	int32_t columns_;
};

} // namespace

void castTerrainLight(const TableView &heights)
{
	if (!heights.present())
		return;

	const int32_t rows = std::min((2 * heights.ys) / 3, heights.ys);
	const int32_t columns = heights.xs / 2;
	for (int32_t y = 0; y < rows; ++y)
	{
		RowLighting row(heights.cells + static_cast<int64_t>(y) * heights.xs, columns);
		row.run();
	}
}

} // namespace perspective
