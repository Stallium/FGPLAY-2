/*
** camera-projection.cpp
**
** compute_m7: for every screen row between the horizon and the bottom, work
** out which map row it shows, how wide a strip of the map it spans, where
** each column samples once the map is rotated, how much fog the row gets
** and how tall a map pixel of height looks on that row.
*/

#include "perspective-core.h"
#include "perspective-math.h"

#include <algorithm>

namespace perspective
{

namespace
{

/* The camera numbers after the 2n+1 adjustment, plus the values that do
 * not change from row to row. */
struct Camera
{
	int32_t halfWidth;  /* a: rotation centre column */
	int32_t pivot;      /* P */
	int32_t altitude;   /* H */
	int32_t lift;       /* (H - D) * cos(tilt), the row-independent part */
	int32_t tiltSin;
	int32_t slope;      /* horizontal scale = slope * row + offset */
	int32_t offset;
	int32_t turnCos;
	int32_t turnSin;
	int32_t zoom;
};

Camera makeCamera(int32_t tableWidth, const ProjectionSetup &s)
{
	Camera c;
	c.halfWidth = tableWidth / 2;
	c.pivot = s.pivotRow;
	c.altitude = s.altitude;
	c.lift = wrap::mul(wrap::sub(s.altitude, s.eyeDistance), wrap::tagged(s.tiltCos));
	c.tiltSin = wrap::tagged(s.tiltSin);
	c.slope = wrap::tagged(s.spreadSlope);
	c.offset = wrap::tagged(s.spreadOffset);
	c.turnCos = wrap::tagged(s.turnCos);
	c.turnSin = wrap::tagged(s.turnSin);
	c.zoom = s.zoom;
	return c;
}

/* Map row (before rotation) that screen row y looks at. */
int32_t sourceRow(const Camera &c, int32_t y)
{
	const int32_t fromPivot = wrap::sub(y, c.pivot);
	const int32_t depth = wrap::floorShift(
		wrap::add(c.lift, wrap::mul(fromPivot, c.tiltSin)), 12);
	const int32_t reach = wrap::quot(wrap::mul(c.altitude, fromPivot), depth);
	return wrap::add(wrap::floorShift(wrap::mul(reach, c.zoom), 12), c.pivot);
}

/* Horizontal map distance from the centre seen at `columnsFromCentre`
 * columns away from it, on a row whose scale divisor is `spread`. */
int32_t sideReach(const Camera &c, int32_t columnsFromCentre, int32_t spread)
{
	const int32_t span = wrap::quot(wrap::mul(columnsFromCentre, 1 << 18), spread);
	return wrap::floorShift(wrap::mul(span, c.zoom), 12);
}

void storeSample(const TableView &table, int32_t column, int32_t row,
                 const Camera &c, int32_t across, int32_t along)
{
	const int32_t mapY = wrap::add(c.pivot, wrap::floorShift(
		wrap::add(wrap::mul(across, c.turnSin), wrap::mul(along, c.turnCos)), 12));
	const int32_t mapX = wrap::add(c.halfWidth, wrap::floorShift(
		wrap::sub(wrap::mul(across, c.turnCos), wrap::mul(along, c.turnSin)), 12));
	table.write(column, row, 0, mapX);
	table.write(column, row, 1, mapY);
}

/* Fog of a row `distance` map pixels beyond the pivot: the seed colour is
 * reached at 960 pixels (thirty tiles). */
uint8_t fogShare(uint8_t seed, int32_t distance)
{
	const int32_t share = std::min(wrap::floorDiv(wrap::mul(seed, distance), 960), 255);
	return static_cast<uint8_t>(share & 0xFF);
}

void storeRowData(const ImageView &rowData, int32_t y, const Camera &c,
                  int32_t mapRow, int32_t spread, const uint8_t seed[4])
{
	if (y < 0 || y >= rowData.width)
		return;

	const int32_t distance = wrap::sub(c.pivot, mapRow);
	if (distance >= 0)
	{
		uint8_t *fog = rowData.at(y, 0);
		fog[0] = fogShare(seed[0], distance);
		fog[1] = fogShare(seed[1], distance);
		fog[2] = fogShare(seed[2], distance);
		fog[3] = seed[3];
	}

	if (rowData.height < 2)
		return;

	/* Map pixels covered by half the screen width on this row. */
	int32_t halfSpan = sideReach(c, c.halfWidth, spread);
	if (halfSpan == 0)
		halfSpan = 1;
	const int32_t relief = wrap::quot(wrap::mul(c.halfWidth, c.tiltSin), halfSpan);
	const int32_t depth = wrap::quot(wrap::mul(c.halfWidth, 4096), halfSpan);

	uint8_t *coeff = rowData.at(y, 1);
	coeff[0] = static_cast<uint8_t>((relief >> 8) & 0xFF);
	coeff[1] = static_cast<uint8_t>(relief & 0xFF);
	coeff[2] = static_cast<uint8_t>((depth >> 8) & 0xFF);
	coeff[3] = static_cast<uint8_t>(depth & 0xFF);
}

} // namespace

void projectRows(const TableView &table, const ImageView &rowData,
                 const ProjectionSetup &setup)
{
	if (!table.present() || !rowData.present())
		return;

	/* The fog seed is read before anything is written: row 0 of the
	 * computed range may overwrite pixel (0, 0). */
	uint8_t seed[4];
	{
		const uint8_t *px = rowData.at(0, 0);
		seed[0] = px[0];
		seed[1] = px[1];
		seed[2] = px[2];
		seed[3] = px[3];
	}

	const Camera c = makeCamera(table.xs, setup);
	const int32_t width = table.xs;

	const int32_t firstRow = std::max(setup.horizonRow, setup.firstRow);
	int64_t endRow = setup.extendedRows
		? 2 * static_cast<int64_t>(setup.endRow) - setup.firstRow
		: setup.endRow;
	/* Rows past both the table and the row data have nowhere to go. */
	endRow = std::min<int64_t>(endRow, std::max(table.ys, rowData.width));
	const int32_t lastRow = static_cast<int32_t>(std::max<int64_t>(endRow, 0));

	const int32_t firstColumn = std::max(setup.firstColumn, 0);

	for (int32_t y = std::max(firstRow, 0); y < lastRow; ++y)
	{
		const int32_t mapRow = sourceRow(c, y);
		const int32_t along = wrap::sub(mapRow, c.pivot);
		const int32_t spread = wrap::add(wrap::mul(c.slope, y), c.offset);

		if (y < table.ys)
		{
			for (int32_t x = firstColumn; x < c.halfWidth; ++x)
			{
				const int32_t reach = sideReach(c, c.halfWidth - x, spread);
				storeSample(table, x, y, c, wrap::neg(reach), along);
				storeSample(table, width - 1 - x, y, c, reach, along);
			}
		}

		storeRowData(rowData, y, c, mapRow, spread, seed);
	}
}

} // namespace perspective
