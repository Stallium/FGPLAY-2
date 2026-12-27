// perspective-core-probe.cpp
//
// Standalone acceptance test of the perspective pixel core (src/perspective),
// built without Ruby, SDL or GL. It implements the acceptance cases TC-01 to
// TC-21 that concern pixels and
// tables; the Ruby-facing parts (argument handling, interception, GPU
// synchronisation, build wiring) are covered by
// tools/test_perspective_map_bridge.rb and the engine build.
//
// Tolerances: level A (exact) everywhere, except the ground glow next to
// one-pixel steps (TC-06), which uses our own falloff curve and is compared
// at level B (each value within 2 of the reference, same sign).
//
// Build and run (from the engine root, ThirdParty/mkxp-z-apple-mobile):
//
//   c++ -std=c++14 -O2 -Wall -Wextra -Isrc/perspective
//       tests/perspective-core/perspective-core-probe.cpp src/perspective/*.cpp
//       -o <fresh dir>/perspective-core-probe          (one command line)
//   <fresh dir>/perspective-core-probe            acceptance cases
//   <fresh dir>/perspective-core-probe fuzz 4000  TC-20 (build with
//       -fsanitize=address,undefined for the out-of-bounds check)
//   <fresh dir>/perspective-core-probe perf       TC-21 timings
//
// Scripts/ios-engine/test-perspective-core.sh runs all three, plus the Ruby
// test of the postload, in a temporary folder of its own.

#include "perspective-core.h"

#include <algorithm>
#include <chrono>
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <random>
#include <string>
#include <vector>

using namespace perspective;

/* ---- Small test framework -------------------------------------------------- */

namespace
{

struct CaseLog
{
	std::string name;
	int checks = 0;
	int failures = 0;
	std::string tolerance = "A";
};

std::vector<CaseLog> g_cases;

CaseLog &current()
{
	return g_cases.back();
}

void beginCase(const char *name, const char *tolerance = "A")
{
	CaseLog log;
	log.name = name;
	log.tolerance = tolerance;
	g_cases.push_back(log);
}

void check(bool ok, const std::string &what)
{
	++current().checks;
	if (ok)
		return;
	++current().failures;
	if (current().failures <= 12)
		std::printf("  FAIL [%s] %s\n", current().name.c_str(), what.c_str());
}

std::string fmt(const char *format, ...) __attribute__((format(printf, 1, 2)));
std::string fmt(const char *format, ...)
{
	char buffer[512];
	va_list args;
	va_start(args, format);
	std::vsnprintf(buffer, sizeof buffer, format, args);
	va_end(args);
	return buffer;
}

/* ---- Owned images and tables ------------------------------------------------ */

struct Rgba
{
	int r, g, b, a;
};

bool operator==(const Rgba &x, const Rgba &y)
{
	return x.r == y.r && x.g == y.g && x.b == y.b && x.a == y.a;
}

std::string str(const Rgba &c)
{
	return fmt("(%d,%d,%d,%d)", c.r, c.g, c.b, c.a);
}

struct Image
{
	int w = 0;
	int h = 0;
	std::vector<uint8_t> bytes;

	Image() {}
	Image(int width, int height) : w(width), h(height), bytes(static_cast<size_t>(width * height * 4), 0) {}

	ImageView view()
	{
		ImageView v;
		v.pixels = bytes.data();
		v.width = w;
		v.height = h;
		v.pitch = w * 4;
		return v;
	}

	uint8_t *px(int x, int y)
	{
		return &bytes[static_cast<size_t>((y * w + x) * 4)];
	}

	Rgba get(int x, int y) const
	{
		const uint8_t *p = &bytes[static_cast<size_t>((y * w + x) * 4)];
		return Rgba{p[0], p[1], p[2], p[3]};
	}

	void set(int x, int y, Rgba c)
	{
		uint8_t *p = px(x, y);
		p[0] = static_cast<uint8_t>(c.r);
		p[1] = static_cast<uint8_t>(c.g);
		p[2] = static_cast<uint8_t>(c.b);
		p[3] = static_cast<uint8_t>(c.a);
	}

	void fill(Rgba c)
	{
		for (int y = 0; y < h; ++y)
			for (int x = 0; x < w; ++x)
				set(x, y, c);
	}

	void fillRect(int x0, int y0, int rw, int rh, Rgba c)
	{
		for (int y = y0; y < y0 + rh; ++y)
			for (int x = x0; x < x0 + rw; ++x)
				set(x, y, c);
	}
};

struct Table
{
	int xs = 0, ys = 0, zs = 0;
	std::vector<int16_t> cells;

	Table() {}
	Table(int x, int y, int z) : xs(x), ys(y), zs(z), cells(static_cast<size_t>(x * y * z), 0) {}

	TableView view()
	{
		TableView v;
		v.cells = cells.data();
		v.xs = xs;
		v.ys = ys;
		v.zs = zs;
		return v;
	}

	int16_t &at(int x, int y, int z = 0)
	{
		return cells[static_cast<size_t>(x + xs * (y + ys * z))];
	}
};

/* Compares two renders: RGBA where either has alpha > 0, alpha everywhere. */
int countDifferences(const Image &a, const Image &b, int firstRow = 0)
{
	int diff = 0;
	for (int y = firstRow; y < a.h; ++y)
		for (int x = 0; x < a.w; ++x)
		{
			const Rgba p = a.get(x, y), q = b.get(x, y);
			if (p.a != q.a)
				++diff;
			else if (p.a > 0 && !(p == q))
				++diff;
		}
	return diff;
}

struct Box
{
	int left = 1 << 30, top = 1 << 30, right = -1, bottom = -1;
	bool empty() const { return right < 0; }
};

Box changedBox(const Image &a, const Image &b)
{
	Box box;
	for (int y = 0; y < a.h; ++y)
		for (int x = 0; x < a.w; ++x)
			if (!(a.get(x, y) == b.get(x, y)))
			{
				box.left = std::min(box.left, x);
				box.right = std::max(box.right, x);
				box.top = std::min(box.top, y);
				box.bottom = std::max(box.bottom, y);
			}
	return box;
}

/* ---- Reference scene SR (section 6.0) ---------------------------------------- */

ProjectionSetup referenceCamera()
{
	ProjectionSetup c;
	c.tiltCos = 1024;
	c.tiltSin = 1774;
	c.altitude = 120;
	c.pivotRow = 24;
	c.spreadSlope = 3252;
	c.spreadOffset = -21707;
	c.horizonRow = 10;
	c.turnCos = 2048;
	c.turnSin = 0;
	c.eyeDistance = 90;
	c.zoom = 4096;
	c.firstColumn = 0;
	c.endColumn = 64;
	c.firstRow = 0;
	c.endRow = 48;
	c.extendedRows = false;
	return c;
}

struct Scene
{
	/* inputs */
	bool relief = false;
	int blockX = 1, blockY = 2;
	Rgba seed{0, 0, 0, 0};
	ProjectionSetup camera = referenceCamera();
	int tableRows = 48;
	int rowDataWidth = 64;

	/* resources */
	Image render{64, 48};
	Image rowData;
	Image tileset{256, 64}, tileHeights{256, 64};
	Image atlas{512, 32};
	Image wallTexture{160, 32};
	Image wallAtlas{160, 64};
	Table cells{16, 4, 1};
	Image pattern{2, 2};
	Table heights{256, 192, 1};
	Table projection;

	FrameRenderer renderer;
	std::vector<Billboard> sprites;

	void prepare()
	{
		tileset.fillRect(0, 0, 32, 32, Rgba{30, 160, 40, 255});
		tileset.fillRect(32, 0, 32, 32, Rgba{200, 60, 40, 255});
		tileHeights.fillRect(0, 0, 32, 32, Rgba{0, 0, 0, 255});
		tileHeights.fillRect(32, 0, 32, 32, Rgba{255, 255, 255, 255});

		TileArt art;
		art.tileset = tileset.view();
		art.tileHeights = tileHeights.view();
		TileStack stacks[2];
		stacks[0].slot = 0;
		stacks[0].layerIds[0] = 384;
		stacks[0].shrubLayer = 3;
		stacks[1].slot = 1;
		stacks[1].layerIds[0] = 385;
		stacks[1].shrubLayer = 3;
		composeTileAtlas(atlas.view(), art, stacks, 2, 3);

		wallTexture.fillRect(0, 0, 32, 32, Rgba{255, 0, 0, 255});
		for (int k = 1; k <= 4; ++k)
			for (int i = 0; i < 32; ++i)
				for (int j = 0; j < 32; ++j)
					wallTexture.set(32 * k + j, i, Rgba{32 + 6 * i, 8 * j, 50 * k, 255});
		WallSkin skin;
		skin.band = 1;
		skin.tileValue = 385;
		skin.texture = wallTexture.view();
		composeWallAtlas(wallAtlas.view(), ImageView(), &skin, 1);

		cells.at(4 * blockX, blockY) = 1;
		cells.at(4 * blockX + 1, blockY) = 1;

		if (relief)
		{
			pattern.set(0, 0, Rgba{0, 0, 0, 255});
			pattern.set(1, 0, Rgba{128, 128, 128, 255});
			pattern.set(0, 1, Rgba{64, 64, 64, 255});
			pattern.set(1, 1, Rgba{255, 255, 255, 255});
		}
		bakeHeightField(heights.view(), pattern.view(), atlas.view(), cells.view(), 3);
		castTerrainLight(heights.view());

		project();
	}

	void project()
	{
		projection = Table(64, tableRows, 2);
		rowData = Image(rowDataWidth, 3);
		rowData.set(0, 0, seed);
		projectRows(projection.view(), rowData.view(), camera);
	}

	FrameSetup frame()
	{
		FrameSetup f;
		f.target = render.view();
		f.projection = projection.view();
		f.rowData = rowData.view();
		f.heights = heights.view();
		f.atlas = atlas.view();
		f.cells = cells.view();
		f.wallAtlas = wallAtlas.view();
		f.firstColumn = 0;
		f.endColumn = 64;
		f.firstRow = 0;
		f.endRow = 48;
		f.horizonRow = 10;
		f.scrollX = 16;
		f.scrollY = 0;
		f.layers = 3;
		f.billboards = sprites.empty() ? nullptr : sprites.data();
		f.billboardCount = sprites.size();
		return f;
	}

	int draw()
	{
		const FrameSetup f = frame();
		return renderer.render(f);
	}

	int draw(const FrameSetup &f)
	{
		return renderer.render(f);
	}
};

const Rgba kGround{30, 160, 40, 255};
const Rgba kShadow{0, 110, 0, 255};
const Rgba kTop{200, 60, 40, 255};

void expectPixel(const Image &img, int x, int y, Rgba want, const char *label = "")
{
	const Rgba got = img.get(x, y);
	check(got == want, fmt("%s pixel (%d,%d) = %s, want %s", label, x, y, str(got).c_str(), str(want).c_str()));
}

void expectTransparent(const Image &img, int x, int y, const char *label = "")
{
	check(img.get(x, y).a == 0, fmt("%s pixel (%d,%d) alpha %d, want 0", label, x, y, img.get(x, y).a));
}

/* ---- TC-01, TC-02: bitmap helpers -------------------------------------------- */

void tc01()
{
	beginCase("TC-01 apply_opacity");
	const int alphas[4] = {255, 100, 1, 0};
	struct Run { int opacity; int want[4]; };
	const Run runs[] = {
		{127, {127, 50, 0, 0}},
		{255, {255, 100, 1, 0}},
		{0, {0, 0, 0, 0}},
		{300, {255, 100, 1, 0}},
		{-5, {0, 0, 0, 0}},
	};
	for (const Run &run : runs)
	{
		Image img(4, 1);
		for (int x = 0; x < 4; ++x)
			img.set(x, 0, Rgba{10 + x, 20, 30, alphas[x]});
		fadeAlpha(img.view(), run.opacity);
		for (int x = 0; x < 4; ++x)
		{
			const Rgba got = img.get(x, 0);
			check(got.a == run.want[x], fmt("opacity %d: alpha[%d] = %d, want %d", run.opacity, x, got.a, run.want[x]));
			check(got.r == 10 + x && got.g == 20 && got.b == 30, "colour must not change");
		}
	}
	fadeAlpha(ImageView(), 127); /* absent bitmap: no effect, no crash */
}

void tc02()
{
	beginCase("TC-02 apply_zoom");
	Image src(2, 2);
	src.set(0, 0, Rgba{0, 0, 0, 255});
	src.set(1, 0, Rgba{255, 255, 255, 255});
	src.set(0, 1, Rgba{100, 0, 0, 255});
	src.set(1, 1, Rgba{0, 0, 0, 0});

	const Rgba smooth[4][4] = {
		{{0, 0, 0, 255}, {127, 127, 127, 255}, {255, 255, 255, 255}, {255, 255, 255, 255}},
		{{50, 0, 0, 255}, {88, 63, 63, 191}, {127, 127, 127, 127}, {127, 127, 127, 127}},
		{{100, 0, 0, 255}, {50, 0, 0, 127}, {0, 0, 0, 0}, {0, 0, 0, 0}},
		{{100, 0, 0, 255}, {50, 0, 0, 127}, {0, 0, 0, 0}, {0, 0, 0, 0}},
	};
	Image dst(4, 4);
	resampleImage(dst.view(), src.view(), true);
	for (int y = 0; y < 4; ++y)
		for (int x = 0; x < 4; ++x)
			expectPixel(dst, x, y, smooth[y][x], "smooth");

	const Rgba black{0, 0, 0, 255}, white{255, 255, 255, 255}, red{100, 0, 0, 255}, clear{0, 0, 0, 0};
	const Rgba nearest[4][4] = {
		{black, black, white, white},
		{black, black, white, white},
		{red, red, clear, clear},
		{red, red, clear, clear},
	};
	Image dst2(4, 4);
	resampleImage(dst2.view(), src.view(), false);
	for (int y = 0; y < 4; ++y)
		for (int x = 0; x < 4; ++x)
			expectPixel(dst2, x, y, nearest[y][x], "nearest");

	/* All four neighbours transparent: only the alpha is cleared. */
	Image dst3(4, 4);
	dst3.fill(Rgba{9, 8, 7, 6});
	resampleImage(dst3.view(), src.view(), true);
	expectPixel(dst3, 2, 2, Rgba{9, 8, 7, 0}, "untouched rgb");
}

/* ---- TC-03 .. TC-05: projection ---------------------------------------------- */

struct Cell { int tx, ty; };

void expectRow(Table &t, int y, const int columns[8], const Cell want[8], const char *label)
{
	for (int k = 0; k < 8; ++k)
	{
		const int x = columns[k];
		check(t.at(x, y, 0) == want[k].tx && t.at(x, y, 1) == want[k].ty,
		      fmt("%s row %d col %d = (%d,%d), want (%d,%d)", label, y, x, t.at(x, y, 0), t.at(x, y, 1),
		          want[k].tx, want[k].ty));
	}
}

int relief16(const Image &rowData, int y)
{
	const Rgba c = rowData.get(y, 1);
	return (c.r << 8) | c.g;
}

int depth16(const Image &rowData, int y)
{
	const Rgba c = rowData.get(y, 1);
	return (c.b << 8) | c.a;
}

void tc03()
{
	beginCase("TC-03 compute_m7 projection, fog, coefficients");
	Table t(64, 48, 2);
	std::fill(t.cells.begin(), t.cells.end(), int16_t(0x5555));
	Image rows(64, 3);
	rows.set(0, 0, Rgba{240, 200, 160, 255});
	projectRows(t.view(), rows.view(), referenceCamera());

	const int cols[8] = {0, 1, 16, 31, 32, 48, 62, 63};
	const Cell r47[8] = {{0, 105}, {1, 105}, {16, 105}, {31, 105}, {31, 105}, {47, 105}, {61, 105}, {62, 105}};
	const Cell r36[8] = {{-12, 81}, {-11, 81}, {10, 81}, {30, 81}, {32, 81}, {54, 81}, {73, 81}, {74, 81}};
	const Cell r24[8] = {{-43, 23}, {-41, 23}, {-6, 23}, {29, 23}, {34, 24}, {71, 24}, {104, 24}, {106, 24}};
	const Cell r15[8] = {{-122, -131}, {-118, -131}, {-45, -131}, {28, -131}, {36, -131}, {114, -131}, {182, -131}, {186, -130}};
	const Cell r10[8] = {{-355, -817}, {-343, -817}, {-161, -817}, {20, -817}, {44, -817}, {237, -817}, {407, -817}, {419, -817}};
	expectRow(t, 47, cols, r47, "TC-03");
	expectRow(t, 36, cols, r36, "TC-03");
	expectRow(t, 24, cols, r24, "TC-03");
	expectRow(t, 15, cols, r15, "TC-03");
	expectRow(t, 10, cols, r10, "TC-03");

	struct RowWant { int y; Rgba fog; int r1, r2; };
	const RowWant want[] = {
		{47, {0, 0, 0, 0}, 3663, 4228},
		{36, {0, 0, 0, 0}, 2641, 3048},
		{24, {0, 0, 0, 255}, 1534, 1771},
		{15, {38, 32, 25, 255}, 737, 851},
		{10, {210, 175, 140, 255}, 293, 338},
	};
	for (const RowWant &w : want)
	{
		check(rows.get(w.y, 0) == w.fog, fmt("fog row %d = %s, want %s", w.y, str(rows.get(w.y, 0)).c_str(), str(w.fog).c_str()));
		check(relief16(rows, w.y) == w.r1, fmt("R1 row %d = %d, want %d", w.y, relief16(rows, w.y), w.r1));
		check(depth16(rows, w.y) == w.r2, fmt("R2 row %d = %d, want %d", w.y, depth16(rows, w.y), w.r2));
	}

	/* Rows above the horizon and unrelated row data are untouched. */
	bool untouched = true;
	for (int y = 0; y < 10; ++y)
		for (int x = 0; x < 64; ++x)
			untouched = untouched && t.at(x, y, 0) == 0x5555 && t.at(x, y, 1) == 0x5555;
	check(untouched, "rows 0..9 of the table must keep the sentinel");
	for (int y = 1; y < 10; ++y)
		check(rows.get(y, 0) == (Rgba{0, 0, 0, 0}) && rows.get(y, 1) == (Rgba{0, 0, 0, 0}),
		      fmt("row data column %d must stay untouched", y));
	check(rows.get(0, 0) == (Rgba{240, 200, 160, 255}), "the fog seed stays in place");
	bool row2 = true;
	for (int x = 0; x < 64; ++x)
		row2 = row2 && rows.get(x, 2) == (Rgba{0, 0, 0, 0});
	check(row2, "row 2 of the row data is not written by compute_m7");

	/* A 12-element array (V1.2.1) behaves as the defaults for 11..15. */
	ProjectionSetup legacy = referenceCamera();
	legacy.endColumn = 64;
	legacy.endRow = 48;
	Table t2(64, 48, 2);
	std::fill(t2.cells.begin(), t2.cells.end(), int16_t(0x5555));
	Image rows2(64, 3);
	rows2.set(0, 0, Rgba{240, 200, 160, 255});
	projectRows(t2.view(), rows2.view(), legacy);
	check(t2.cells == t.cells && rows2.bytes == rows.bytes, "defaults equal the explicit reference camera");

	/* Division by zero and wrap-around must not crash. */
	ProjectionSetup zero;
	zero.endRow = 48;
	projectRows(t2.view(), rows2.view(), zero);
	ProjectionSetup huge = referenceCamera();
	huge.spreadSlope = 0;
	huge.spreadOffset = 0;
	huge.zoom = 0x7FFFFFFF;
	huge.altitude = 0x7FFFFFF;
	projectRows(t2.view(), rows2.view(), huge);
	check(true, "degenerate cameras");
}

void tc04()
{
	beginCase("TC-04 compute_m7 rotation");
	ProjectionSetup cam = referenceCamera();
	cam.turnCos = 1774;
	cam.turnSin = 1024;
	Table t(64, 48, 2);
	Image rows(64, 3);
	rows.set(0, 0, Rgba{240, 200, 160, 0});
	projectRows(t.view(), rows.view(), cam);
	const int cols[8] = {0, 1, 16, 31, 32, 48, 62, 63};
	const Cell r47[8] = {{-36, 78}, {-35, 79}, {-22, 86}, {-9, 94}, {-9, 94}, {5, 102}, {17, 109}, {18, 109}};
	const Cell r24[8] = {{-33, -14}, {-31, -13}, {-1, 5}, {30, 22}, {33, 25}, {65, 43}, {94, 60}, {96, 61}};
	const Cell r10[8] = {{116, -898}, {127, -892}, {284, -801}, {441, -710}, {462, -698}, {629, -602}, {777, -517}, {787, -511}};
	expectRow(t, 47, cols, r47, "TC-04");
	expectRow(t, 24, cols, r24, "TC-04");
	expectRow(t, 10, cols, r10, "TC-04");
	check(rows.get(10, 0) == (Rgba{210, 175, 140, 0}), "fog row 10 (subtractive seed)");
	check(rows.get(24, 0) == (Rgba{0, 0, 0, 0}), "fog row 24");
}

void tc05()
{
	beginCase("TC-05 compute_m7 less_cut");
	ProjectionSetup cam = referenceCamera();
	cam.extendedRows = true;
	Table t(64, 96, 2);
	Image rows(96, 3);
	projectRows(t.view(), rows.view(), cam);
	struct Probe { int y, x, tx, ty; };
	const Probe probes[] = {
		{95, 0, 17, 136}, {95, 32, 31, 136}, {95, 63, 45, 136},
		{47, 0, 0, 105}, {47, 32, 31, 105}, {47, 63, 62, 105},
		{10, 0, -355, -817}, {10, 32, 44, -817}, {10, 63, 419, -817},
	};
	for (const Probe &p : probes)
		check(t.at(p.x, p.y, 0) == p.tx && t.at(p.x, p.y, 1) == p.ty,
		      fmt("row %d col %d = (%d,%d), want (%d,%d)", p.y, p.x, t.at(p.x, p.y, 0), t.at(p.x, p.y, 1), p.tx, p.ty));

	/* A table lower than the range: nothing is written past its end. */
	std::vector<int16_t> guarded(64 * 60 * 2 + 64, int16_t(0x1234));
	TableView low;
	low.cells = guarded.data();
	low.xs = 64;
	low.ys = 60;
	low.zs = 2;
	Image narrow(80, 3);
	projectRows(low, narrow.view(), cam);
	bool intact = true;
	for (size_t i = 64 * 60 * 2; i < guarded.size(); ++i)
		intact = intact && guarded[i] == 0x1234;
	check(intact, "no write past a short table");
}

/* ---- TC-06: apply_lighting ------------------------------------------------------ */

void tc06()
{
	beginCase("TC-06 apply_lighting", "A for shadows and zeros, B (+-2) for step glow");
	struct Row { const char *name; std::vector<int> h; std::vector<int> want; };
	auto repeat = [](int value, int count) { return std::vector<int>(static_cast<size_t>(count), value); };
	auto join = [](std::vector<int> a, const std::vector<int> &b) { a.insert(a.end(), b.begin(), b.end()); return a; };

	std::vector<Row> rows;
	rows.push_back({"flat", repeat(0, 8), repeat(0, 8)});
	rows.push_back({"rise 1 then drop", {0, 0, 0, 0, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0},
	                {14, 14, 14, 14, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0}});
	rows.push_back({"rise 3, drop 3", {0, 0, 0, 3, 3, 3, 3, 3, 0, 0, 0, 0},
	                {0, 0, 0, 0, 0, 0, 0, 0, -50, -50, -50, 0}});
	rows.push_back({"two-step ramp", {0, 0, 0, 1, 1, 1, 2, 2, 2, 2, 2},
	                {18, 18, 18, 18, 18, 18, 0, 0, 0, 0, 0}});
	rows.push_back({"ledge with long shadow", join({6, 6, 6}, repeat(3, 12)),
	                join({0, 0, 0, -50, -50, -50}, repeat(0, 9))});
	rows.push_back({"staircase down", {3, 3, 3, 2, 2, 2, 1, 1, 1, 1, 1},
	                {0, 0, 0, -18, -18, -18, 0, 0, 0, 0, 0}});
	rows.push_back({"long plateau", join(join(repeat(0, 20), repeat(1, 40)), repeat(0, 20)),
	                join(repeat(2, 20), repeat(0, 60))});

	for (const Row &row : rows)
	{
		const int width = static_cast<int>(row.h.size());
		Table t(2 * width, 3, 1);
		for (int x = 0; x < width; ++x)
		{
			t.at(2 * x, 0) = static_cast<int16_t>(8 * row.h[static_cast<size_t>(x)]);
			t.at(2 * x + 1, 2) = 77; /* row 2 is beyond 2*ysize/3 */
		}
		castTerrainLight(t.view());
		for (int x = 0; x < width; ++x)
		{
			const int got = t.at(2 * x + 1, 0);
			const int want = row.want[static_cast<size_t>(x)];
			const bool exact = want == 0 || want == -50;
			const bool ok = exact ? got == want
			                      : (std::abs(got - want) <= 2 && (got > 0) == (want > 0) && got != 0);
			check(ok, fmt("%s: plane 1 at %d = %d, want %d%s", row.name, x, got, want, exact ? "" : " (+-2)"));
			check(t.at(2 * x, 0) == 8 * row.h[static_cast<size_t>(x)], "plane 0 untouched");
			check(t.at(2 * x + 1, 1) == 0, "flat second row unchanged");
			check(t.at(2 * x + 1, 2) == 77, "third row not processed");
		}
	}

	/* Our own falloff: +45 next to the step, smooth and non-increasing down
	 * to +1 at fifty pixels. */
	check(stepGlow(0) == 0 && stepGlow(1) == 45 && stepGlow(50) == 1, "glow end points");
	for (int k = 2; k <= 50; ++k)
		check(stepGlow(k) <= stepGlow(k - 1) && stepGlow(k) >= 1, fmt("glow monotone at %d", k));
}

/* ---- TC-07: draw_heightmap ------------------------------------------------------- */

void tc07()
{
	beginCase("TC-07 draw_heightmap");
	struct Probe { int x, y, a, b; };
	auto run = [&](const uint8_t layerBytes[4], const Probe *probes, size_t n, const char *label) {
		Image atlas(512, 32);
		for (int ty = 0; ty < 32; ++ty)
			for (int tx = 0; tx < 32; ++tx)
			{
				uint8_t *meta = atlas.px(2 * tx + 1, ty);
				std::memcpy(meta, layerBytes, 4);
			}
		Table cells(4, 1, 1);
		Image pattern(2, 2);
		pattern.set(0, 0, Rgba{0, 0, 0, 255});
		pattern.set(1, 0, Rgba{128, 128, 128, 255});
		pattern.set(0, 1, Rgba{64, 64, 64, 255});
		pattern.set(1, 1, Rgba{255, 255, 255, 255});
		Table heights(64, 48, 1);
		for (int y = 0; y < 32; ++y)
			for (int x = 0; x < 32; ++x)
				heights.at(2 * x + 1, y) = 99;
		bakeHeightField(heights.view(), pattern.view(), atlas.view(), cells.view(), 3);
		for (size_t i = 0; i < n; ++i)
		{
			const Probe &p = probes[i];
			const int a = heights.at(2 * p.x, p.y);
			const int b = heights.cells[static_cast<size_t>(2 * 32 * 32 + p.y * 32 + p.x)];
			check(a == p.a && b == p.b, fmt("%s (%d,%d): A=%d B=%d, want %d/%d", label, p.x, p.y, a, b, p.a, p.b));
		}
		bool shadeKept = true;
		for (int y = 0; y < 32; ++y)
			for (int x = 0; x < 32; ++x)
				shadeKept = shadeKept && heights.at(2 * x + 1, y) == 99;
		check(shadeKept, fmt("%s: plane 1 of region A unchanged", label));
	};

	const uint8_t none[4] = {0, 0, 0, 0};
	const Probe pattern[] = {
		{0, 0, 0, 0}, {8, 0, 64, 64}, {16, 0, 128, 128}, {31, 0, 128, 128}, {0, 16, 64, 64},
		{16, 16, 255, 255}, {31, 16, 255, 255}, {0, 31, 64, 64}, {16, 31, 255, 255}, {31, 31, 255, 255},
	};
	run(none, pattern, sizeof pattern / sizeof pattern[0], "pattern");

	const uint8_t layered[4] = {40, 80, 24, 2};
	const Probe withLayers[] = {{0, 0, 144, 120}, {16, 0, 272, 248}, {16, 16, 399, 375}};
	run(layered, withLayers, 3, "layers, shrub 2");

	const uint8_t shrubZero[4] = {40, 80, 24, 0};
	const Probe noStanding[] = {{0, 0, 144, 0}};
	run(shrubZero, noStanding, 1, "layers, shrub 0");
}

/* ---- TC-08: tile atlas ------------------------------------------------------------- */

void tc08()
{
	beginCase("TC-08 draw_map_tileset / refresh_map_tileset");
	Image tileset(256, 32), heightsArt(256, 32);
	tileset.fillRect(0, 0, 32, 32, Rgba{10, 200, 10, 255});
	heightsArt.fillRect(0, 0, 32, 32, Rgba{40, 40, 40, 255});
	tileset.fillRect(32, 0, 16, 32, Rgba{99, 99, 99, 0});
	tileset.fillRect(48, 0, 16, 32, Rgba{220, 10, 10, 255});
	heightsArt.fillRect(32, 0, 32, 32, Rgba{80, 80, 80, 255});
	tileset.fillRect(64, 0, 32, 32, Rgba{5, 5, 5, 0});
	heightsArt.fillRect(64, 0, 32, 32, Rgba{24, 24, 24, 255});

	Image autoColour(256, 192), autoHeights(256, 192);
	autoColour.fillRect(128, 0, 32, 32, Rgba{0, 0, 250, 255});
	autoHeights.fillRect(128, 0, 32, 32, Rgba{200, 200, 200, 255});

	TileArt art;
	art.tileset = tileset.view();
	art.tileHeights = heightsArt.view();
	art.autotileColour[1] = autoColour.view();
	art.autotileHeights[1] = autoHeights.view();

	std::vector<TileStack> stacks(4);
	stacks[0].slot = 3;
	stacks[0].layerIds[0] = 384;
	stacks[0].layerIds[1] = 385;
	stacks[0].layerIds[2] = 386;
	stacks[0].shrubLayer = 2;
	stacks[1].slot = 4;
	stacks[1].layerIds[0] = 100;
	stacks[1].shrubLayer = 3;
	stacks[2].slot = 5;
	stacks[2].layerIds[0] = 10;   /* below 48: empty */
	stacks[2].shrubLayer = 1;
	stacks[3].slot = 6;
	stacks[3].layerIds[0] = 200;  /* autotile without image */
	stacks[3].shrubLayer = 1;

	Image atlas(512, 32);
	composeTileAtlas(atlas.view(), art, stacks.data(), stacks.size(), 3);

	/* Atlas pixel column of texel tx of a slot in the first block row. */
	auto texel = [](int slot, int tx, int) { return ((slot % 8) * 32 + tx) * 2; };
	auto meta = [&](int slot, int tx, int ty) { return atlas.get(texel(slot, tx, ty) + 1, ty); };

	expectPixel(atlas, texel(3, 5, 5), 5, Rgba{10, 200, 10, 255}, "slot 3 texel (5,5)");
	expectPixel(atlas, texel(3, 20, 5), 5, Rgba{220, 10, 10, 255}, "slot 3 texel (20,5)");
	check(meta(3, 5, 5) == (Rgba{40, 80, 24, 2}), "slot 3 metadata (5,5)");
	check(meta(3, 20, 5) == (Rgba{40, 80, 24, 2}), "slot 3 metadata (20,5)");
	expectPixel(atlas, texel(4, 0, 0), 0, Rgba{0, 0, 250, 255}, "autotile slot 4");
	check(meta(4, 0, 0) == (Rgba{200, 0, 0, 3}), "autotile metadata");

	bool emptyStays = true;
	for (int slot = 5; slot <= 6; ++slot)
		for (int ty = 0; ty < 32; ++ty)
			for (int tx = 0; tx < 32; ++tx)
				emptyStays = emptyStays && atlas.get(texel(slot, tx, ty), ty) == (Rgba{0, 0, 0, 0}) &&
				             meta(slot, tx, ty) == (Rgba{0, 0, 0, 0});
	check(emptyStays, "ids below 48 and missing autotiles write nothing");

	/* Idempotent. */
	const std::vector<uint8_t> once = atlas.bytes;
	composeTileAtlas(atlas.view(), art, stacks.data(), stacks.size(), 3);
	check(atlas.bytes == once, "composing twice equals composing once");

	/* Refresh: colours only, alpha copied. */
	tileset.fillRect(96, 0, 32, 32, Rgba{9, 9, 9, 128});
	TileStack refresh;
	refresh.slot = 3;
	refresh.layerIds[0] = 387;
	refresh.shrubLayer = 2;
	recolourTileAtlas(atlas.view(), art, &refresh, 1, 3);
	expectPixel(atlas, texel(3, 5, 5), 5, Rgba{9, 9, 9, 128}, "refreshed (5,5)");
	expectPixel(atlas, texel(3, 20, 5), 5, Rgba{9, 9, 9, 128}, "refreshed (20,5)");
	check(meta(3, 5, 5) == (Rgba{40, 80, 24, 2}) && meta(3, 20, 5) == (Rgba{40, 80, 24, 2}),
	      "refresh keeps heights and shrub");
}

/* ---- TC-09: wall atlas ---------------------------------------------------------------- */

void tc09()
{
	beginCase("TC-09 draw_textureset");
	Image texture(160, 64);
	for (int y = 0; y < 64; ++y)
		for (int x = 0; x < 160; ++x)
			texture.set(x, y, Rgba{y, x, 77, 255});
	texture.set(0, 1, Rgba{255, 0, 0, 255});
	texture.set(1, 1, Rgba{0, 255, 0, 255});
	texture.set(2, 1, Rgba{0, 0, 255, 255});
	texture.set(3, 1, Rgba{0, 0, 0, 255});

	Image walls(160, 96);
	WallSkin skin;
	skin.band = 2;
	skin.tileValue = 400;
	skin.texture = texture.view();
	skin.frameCount = 2;
	skin.frameIndex = 1;
	composeWallAtlas(walls.view(), ImageView(), &skin, 1);

	const int codes[4] = {32, 64, 96, 128};
	for (int j = 0; j < 4; ++j)
		check(walls.get(j, 64).r == codes[j], fmt("code at column %d = %d, want %d", j, walls.get(j, 64).r, codes[j]));
	expectPixel(walls, 32, 69, Rgba{1, 37, 77, 255}, "strip 1");
	expectPixel(walls, 64, 69, Rgba{1, 90, 77, 255}, "strip 2");
	expectPixel(walls, 96, 69, Rgba{1, 122, 77, 255}, "strip 3");
	expectPixel(walls, 128, 69, Rgba{1, 133, 77, 255}, "strip 4");
	expectPixel(walls, 39, 69, Rgba{15, 37, 77, 255}, "strip 1, i = 7");
	expectPixel(walls, 71, 69, Rgba{15, 90, 77, 255}, "strip 2, i = 7");
	check(walls.get(0, 64).a == 0, "codes leave the other bytes alone");

	Image faces(256, 192);
	faces.fill(Rgba{0, 0, 0, 255});
	faces.fillRect(64, 0, 32, 32, Rgba{0, 255, 0, 255});
	Image autoTexture(128, 64);
	for (int y = 0; y < 64; ++y)
		for (int x = 0; x < 128; ++x)
			autoTexture.set(x, y, Rgba{y, x, 33, 255});
	WallSkin autoSkin;
	autoSkin.band = 1;
	autoSkin.tileValue = 50;
	autoSkin.texture = autoTexture.view();
	autoSkin.frameCount = 2;
	autoSkin.frameIndex = 1;
	composeWallAtlas(walls.view(), faces.view(), &autoSkin, 1);
	check(walls.get(0, 32).r == 64, fmt("autotile code = %d, want 64", walls.get(0, 32).r));
	expectPixel(walls, 35, 37, Rgba{7, 5, 33, 255}, "autotile strip 1");
	expectPixel(walls, 67, 37, Rgba{7, 58, 33, 255}, "autotile strip 2");
	expectPixel(walls, 99, 37, Rgba{7, 90, 33, 255}, "autotile strip 3");
	expectPixel(walls, 131, 37, Rgba{7, 101, 33, 255}, "autotile strip 4");

	/* Idempotent. */
	const std::vector<uint8_t> once = walls.bytes;
	composeWallAtlas(walls.view(), faces.view(), &autoSkin, 1);
	composeWallAtlas(walls.view(), ImageView(), &skin, 1);
	check(walls.bytes == once, "composing twice equals composing once");
}

/* ---- TC-10 .. TC-13: rendering ----------------------------------------------------- */

const char *const kSilhouette[] = {
	"...........TTTTTTTTTTTTTTTTTTTTT................................",
	"........TTTTTTTTTTTTTTTTTTTTTTTT................................",
	".....TTTTTTTTTTTTTTTTTTTTTTTTTTT................................",
	"....TTTTTTTTTTTTTTTTTTTTTTTTTTTT................................",
	"....wwwwwwwwwwwwwwwwwwwwwwwwwwww................................",
	"....wwwwwwwwwwwwwwwwwwwwwwwwwwww................................",
	"....wwwwwwwwwwwwwwwwwwwwwwwwwwww................................",
	"....wwwwwwwwwwwwwwwwwwwwwwwwwwwwggggggggggggggggggggggg.........",
	"....wwwwwwwwwwwwwwwwwwwwwwwwwwwwggggggggggggggggggggggggg.......",
	"....wwwwwwwwwwwwwwwwwwwwwwwwwwwwggggggggggggggggggggggggggg.....",
	"...gwwwwwwwwwwwwwwwwwwwwwwwwwwwwgggggggggggggggggggggggggggg....",
	".gggwwwwwwwwwwwwwwwwwwwwwwwwwwwwgggggggggggggggggggggggggggggg..",
	"ggggwwwwwwwwwwwwwwwwwwwwwwwwwwwwggggggggggggggggggggggggggggggg.",
	"ggggwwwwwwwwwwwwwwwwwwwwwwwwwwwwgggggggggggggggggggggggggggggggg",
	"ggggwwwwwwwwwwwwwwwwwwwwwwwwwwwwgggggggggggggggggggggggggggggggg",
	"ggggwwwwwwwwwwwwwwwwwwwwwwwwwwwwgggggggggggggggggggggggggggggggg",
	"ggggwwwwwwwwwwwwwwwwwwwwwwwwwwwwssssssssssssssssssgggggggggggggg",
	"ggggwwwwwwwwwwwwwwwwwwwwwwwwwwwwsssssssssssssssssssggggggggggggg",
	"ggggwwwwwwwwwwwwwwwwwwwwwwwwwwwwssssssssssssssssssssgggggggggggg",
	"ggggwwwwwwwwwwwwwwwwwwwwwwwwwwwwsssssssssssssssssssssggggggggggg",
	"ggggwwwwwwwwwwwwwwwwwwwwwwwwwwwwsssssssssssssssssssssggggggggggg",
	"ggggwwwwwwwwwwwwwwwwwwwwwwwwwwwwssssssssssssssssssssssgggggggggg",
	"ggggwwwwwwwwwwwwwwwwwwwwwwwwwwwwsssssssssssssssssssssssggggggggg",
	"ggggwwwwwwwwwwwwwwwwwwwwwwwwwwwwssssssssssssssssssssssssgggggggg",
	"ggggwwwwwwwwwwwwwwwwwwwwwwwwwwwwssssssssssssssssssssssssgggggggg",
	"ggggwwwwwwwwwwwwwwwwwwwwwwwwwwwwsssssssssssssssssssssssssggggggg",
	"ggggwwwwwwwwwwwwwwwwwwwwwwwwwwwwssssssssssssssssssssssssssgggggg",
};

char classify(const Rgba &c)
{
	if (c.a == 0)
		return '.';
	if (c == kGround)
		return 'g';
	if (c == kShadow)
		return 's';
	if (c == kTop)
		return 'T';
	if (c.a == 255 && c.b == 50)
		return 'w';
	return '?';
}

void checkSilhouette(const Image &img, const char *label)
{
	int wrong = 0;
	for (int y = 0; y < 48; ++y)
	{
		for (int x = 0; x < 64; ++x)
		{
			char want = '.';
			if (y >= 42)
				want = 'g';
			else if (y >= 15)
				want = kSilhouette[y - 15][x];
			const char got = classify(img.get(x, y));
			if (got != want)
			{
				++wrong;
				if (wrong <= 6)
					check(false, fmt("%s silhouette (%d,%d) = '%c' %s, want '%c'", label, x, y, got,
					                 str(img.get(x, y)).c_str(), want));
			}
		}
	}
	check(wrong == 0, fmt("%s silhouette: %d pixels differ", label, wrong));
}

void expectReferenceTable(const Image &img, const char *label)
{
	const int tops[3][2] = {{20, 16}, {8, 16}, {5, 17}};
	for (const auto &p : tops)
		expectPixel(img, p[0], p[1], kTop, label);
	expectPixel(img, 4, 19, Rgba{38, 0, 50, 255}, label);
	expectPixel(img, 4, 20, Rgba{44, 0, 50, 255}, label);
	expectPixel(img, 16, 19, Rgba{38, 112, 50, 255}, label);
	expectPixel(img, 16, 30, Rgba{128, 112, 50, 255}, label);
	expectPixel(img, 16, 41, Rgba{218, 112, 50, 255}, label);
	expectPixel(img, 31, 19, Rgba{38, 248, 50, 255}, label);
	expectPixel(img, 31, 41, Rgba{218, 248, 50, 255}, label);
	const int ground[5][2] = {{40, 30}, {50, 31}, {0, 45}, {63, 47}, {3, 25}};
	for (const auto &p : ground)
		expectPixel(img, p[0], p[1], kGround, label);
	expectPixel(img, 44, 38, kShadow, label);
	expectPixel(img, 32, 40, kShadow, label);
	const int off[4][2] = {{63, 10}, {63, 22}, {0, 26}, {1, 25}};
	for (const auto &p : off)
		expectTransparent(img, p[0], p[1], label);
}

Image referenceRender(bool relief = false)
{
	Scene scene;
	scene.relief = relief;
	scene.prepare();
	scene.draw();
	return scene.render;
}

void tc10()
{
	beginCase("TC-10 render_hm7 reference scene");
	Scene scene;
	scene.prepare();
	const int lift = scene.draw();
	expectReferenceTable(scene.render, "top-down");
	checkSilhouette(scene.render, "top-down");
	check(lift == 0, fmt("v_cam on flat ground = %d", lift));

	/* Bottom-up stacking: the top layer covers every wall row and, having
	 * no texture, shows the atlas colour. */
	Scene bottom;
	bottom.prepare();
	FrameSetup f = bottom.frame();
	f.stacking = WallStacking::FromBottom;
	bottom.draw(f);
	const int walls[8][2] = {{4, 19}, {4, 20}, {16, 19}, {16, 30}, {16, 41}, {31, 41}, {31, 19}, {30, 30}};
	for (const auto &p : walls)
		expectPixel(bottom.render, p[0], p[1], kTop, "bottom-up");
	int others = 0;
	for (int y = 0; y < 48; ++y)
		for (int x = 0; x < 64; ++x)
		{
			const bool wall = classify(scene.render.get(x, y)) == 'w';
			if (!wall && !(scene.render.get(x, y) == bottom.render.get(x, y)))
				++others;
		}
	check(others == 0, fmt("bottom-up changes %d non-wall pixels", others));

	/* Fog: additive and subtractive seeds; rows >= 24 are unchanged. */
	struct FogRun { Rgba seed; Rgba at40_22; Rgba at50_23; };
	const FogRun fogs[] = {
		{{240, 200, 160, 255}, {34, 163, 43, 255}, {32, 161, 41, 255}},
		{{240, 200, 160, 0}, {26, 157, 37, 255}, {28, 159, 39, 255}},
	};
	for (const FogRun &run : fogs)
	{
		Scene foggy;
		foggy.seed = run.seed;
		foggy.prepare();
		foggy.draw();
		expectPixel(foggy.render, 40, 22, run.at40_22, "fog");
		expectPixel(foggy.render, 50, 23, run.at50_23, "fog");
		check(countDifferences(foggy.render, scene.render, 24) == 0, "fog leaves rows >= 24 alone");
	}

	/* Face codes (section 3.6.7, in terms of the source texture): code 32
	 * reads strip 1 at column ux, 96 strip 3 at 31 - ux, 64 strip 2 at
	 * 31 - uy, 128 strip 4 at uy. The front face of the block is sampled on
	 * its last map row (uy = 31); pixel (16,30) has ux = 14 and row 16. */
	struct Face { Rgba directionMap; Rgba want; };
	const Face faces[] = {
		{{255, 0, 0, 255}, {128, 112, 50, 255}},
		{{0, 255, 0, 255}, {128, 0, 100, 255}},
		{{0, 0, 255, 255}, {128, 136, 150, 255}},
		{{0, 0, 0, 255}, {128, 248, 200, 255}},
	};
	for (const Face &face : faces)
	{
		Scene coded;
		coded.wallTexture.fillRect(0, 0, 32, 32, face.directionMap);
		coded.prepare();
		/* prepare() paints strip 0 red again; repaint it and rebuild. */
		coded.wallTexture.fillRect(0, 0, 32, 32, face.directionMap);
		WallSkin skin;
		skin.band = 1;
		skin.tileValue = 385;
		skin.texture = coded.wallTexture.view();
		composeWallAtlas(coded.wallAtlas.view(), ImageView(), &skin, 1);
		coded.draw();
		expectPixel(coded.render, 16, 30, face.want, "face code");
	}

	/* Walls raised from the nearest row are drawn black unless no_black
	 * is set (R39): move the block under the bottom edge. */
	for (int keep = 0; keep <= 1; ++keep)
	{
		Scene edge;
		edge.blockY = 3;
		edge.prepare();
		FrameSetup f = edge.frame();
		f.keepLastRow = keep != 0;
		edge.draw(f);
		int black = 0, textured = 0;
		for (int y = 0; y < 48; ++y)
		{
			const Rgba c = edge.render.get(16, y);
			if (c == (Rgba{0, 0, 0, 255}))
				++black;
			else if (c.a == 255 && c.b == 50)
				++textured;
		}
		if (keep)
			check(black == 0 && textured > 0, fmt("no_black: %d black, %d wall pixels", black, textured));
		else
			check(black > 0, fmt("nearest-row walls: %d black pixels", black));
	}
}

void tc11()
{
	beginCase("TC-11 loops, column filters");
	{
		Scene s;
		s.prepare();
		FrameSetup f = s.frame();
		f.wrapX = f.wrapY = true;
		s.draw(f);
		expectPixel(s.render, 63, 10, kShadow, "loop");
		expectPixel(s.render, 63, 22, kGround, "loop");
		expectPixel(s.render, 0, 26, kGround, "loop");
		expectPixel(s.render, 20, 10, Rgba{218, 128, 50, 255}, "loop");
		expectPixel(s.render, 21, 10, Rgba{218, 224, 50, 255}, "loop");
		expectPixel(s.render, 20, 30, Rgba{128, 144, 50, 255}, "loop");
		expectPixel(s.render, 21, 30, Rgba{128, 160, 50, 255}, "loop");
	}
	const Rgba fill{1, 2, 3, 4};
	const Rgba cleared{1, 2, 3, 0};
	{
		Scene s;
		s.prepare();
		s.render.fill(fill);
		FrameSetup f = s.frame();
		f.columnFilter = 1;
		s.draw(f);
		expectPixel(s.render, 20, 16, kTop, "even");
		expectPixel(s.render, 8, 16, kTop, "even");
		expectPixel(s.render, 4, 19, Rgba{38, 0, 50, 255}, "even");
		expectPixel(s.render, 4, 20, Rgba{44, 0, 50, 255}, "even");
		expectPixel(s.render, 16, 19, Rgba{38, 112, 50, 255}, "even");
		expectPixel(s.render, 16, 30, Rgba{128, 112, 50, 255}, "even");
		expectPixel(s.render, 16, 41, Rgba{218, 112, 50, 255}, "even");
		expectPixel(s.render, 20, 30, Rgba{128, 144, 50, 255}, "even");
		expectPixel(s.render, 30, 30, Rgba{128, 240, 50, 255}, "even");
		const int ground[5][2] = {{40, 30}, {50, 31}, {0, 45}, {20, 47}, {38, 25}};
		for (const auto &p : ground)
			expectPixel(s.render, p[0], p[1], kGround, "even");
		const int shade[3][2] = {{44, 38}, {32, 40}, {40, 31}};
		for (const auto &p : shade)
			expectPixel(s.render, p[0], p[1], kShadow, "even");
		expectPixel(s.render, 0, 26, cleared, "even off-map");
		expectPixel(s.render, 20, 10, cleared, "even off-map");
		const int odd[12][2] = {{5, 17}, {31, 41}, {31, 19}, {63, 47}, {63, 10}, {63, 22},
		                        {21, 47}, {21, 30}, {21, 10}, {3, 25}, {35, 25}, {35, 40}};
		for (const auto &p : odd)
			expectPixel(s.render, p[0], p[1], fill, "odd untouched");
	}
	{
		Scene s;
		s.prepare();
		s.render.fill(fill);
		FrameSetup f = s.frame();
		f.columnFilter = 2;
		s.draw(f);
		expectPixel(s.render, 5, 17, kTop, "odd");
		expectPixel(s.render, 31, 41, Rgba{218, 248, 50, 255}, "odd");
		expectPixel(s.render, 31, 19, Rgba{38, 248, 50, 255}, "odd");
		expectPixel(s.render, 21, 30, Rgba{128, 160, 50, 255}, "odd");
		const int ground[4][2] = {{63, 47}, {21, 47}, {3, 25}, {35, 25}};
		for (const auto &p : ground)
			expectPixel(s.render, p[0], p[1], kGround, "odd");
		expectPixel(s.render, 35, 40, kShadow, "odd");
		const int offMap[3][2] = {{63, 10}, {63, 22}, {21, 10}};
		for (const auto &p : offMap)
			expectPixel(s.render, p[0], p[1], cleared, "odd off-map");
		const int even[17][2] = {{20, 16}, {8, 16}, {4, 19}, {4, 20}, {16, 19}, {16, 30}, {16, 41}, {40, 30},
		                         {44, 38}, {50, 31}, {0, 45}, {20, 47}, {20, 30}, {38, 25}, {32, 40}, {0, 26}, {20, 10}};
		for (const auto &p : even)
			expectPixel(s.render, p[0], p[1], fill, "even untouched");
	}
}

/* Test sprite of TC-12: 16x24, warm left half, cold right half. */
Image makeTestSprite()
{
	Image img(16, 24);
	for (int y = 0; y < 24; ++y)
		for (int x = 0; x < 16; ++x)
		{
			const int g = (y == 0 || y == 23) ? 255 : 20;
			img.set(x, y, x < 8 ? Rgba{250, g, 10, 200} : Rgba{10, g, 250, 200});
		}
	return img;
}

Billboard spriteRecord(Image &img, int xA, int yA, int xB, int yB)
{
	Billboard b;
	b.leftX = xA;
	b.leftRow = yA;
	b.rightX = xB;
	b.rightRow = yB;
	b.image = img.view();
	b.frameWidth = img.w;
	b.frameLeft = 0;
	return b;
}

Image renderWith(const std::vector<Billboard> &sprites, Scene *keep = nullptr)
{
	Scene s;
	s.prepare();
	s.sprites = sprites;
	s.draw();
	if (keep)
		*keep = s;
	return s.render;
}

void expectBox(const Box &box, int left, int top, int right, int bottom, const char *label)
{
	check(box.left == left && box.top == top && box.right == right && box.bottom == bottom,
	      fmt("%s: box columns %d..%d rows %d..%d, want %d..%d rows %d..%d", label, box.left, box.right,
	          box.top, box.bottom, left, right, top, bottom));
}

/* First and last changed row of one column. */
void expectColumnSpan(const Image &a, const Image &b, int x, int first, int last, const char *label)
{
	int lo = -1, hi = -1;
	for (int y = 0; y < a.h; ++y)
		if (!(a.get(x, y) == b.get(x, y)))
		{
			if (lo < 0)
				lo = y;
			hi = y;
		}
	check(lo == first && hi == last, fmt("%s column %d: rows %d..%d, want %d..%d", label, x, lo, hi, first, last));
}

void tc12()
{
	beginCase("TC-12 sprites");
	const Image plain = referenceRender();
	Image sprite = makeTestSprite();

	const Billboard base = spriteRecord(sprite, 40, 36, 56, 36);
	const Image normal = renderWith({base});
	expectBox(changedBox(plain, normal), 40, 20, 54, 36, "base");
	expectPixel(normal, 47, 28, Rgba{201, 50, 16, 255}, "base");
	expectPixel(normal, 53, 28, Rgba{14, 50, 203, 255}, "base");

	Billboard swapped = base;
	swapped.swapEnds = true;
	check(renderWith({swapped}).bytes == normal.bytes, "swapping ends of a flat base changes nothing");

	Billboard additive = base;
	additive.blend = 1;
	const Image add = renderWith({additive});
	expectPixel(add, 47, 28, Rgba{225, 175, 47, 255}, "additive");
	expectPixel(add, 53, 28, Rgba{37, 175, 235, 255}, "additive");

	Billboard subtractive = base;
	subtractive.blend = 2;
	const Image sub = renderWith({subtractive});
	expectPixel(sub, 47, 28, Rgba{0, 145, 33, 255}, "subtractive");
	expectPixel(sub, 53, 28, Rgba{23, 145, 0, 255}, "subtractive");

	Billboard lifted = base;
	lifted.lift = 64;
	expectBox(changedBox(plain, renderWith({lifted})), 40, 15, 54, 31, "lift 64");

	Billboard sloped = base;
	sloped.rightRow = 30;
	const Image slopedImg = renderWith({sloped});
	const int slopeCols[5][3] = {{40, 20, 36}, {43, 19, 35}, {46, 19, 34}, {49, 19, 33}, {52, 18, 32}};
	for (const auto &c : slopeCols)
		expectColumnSpan(plain, slopedImg, c[0], c[1], c[2], "sloped");
	sloped.swapEnds = true;
	const Image slopedSwapped = renderWith({sloped});
	const int swappedCols[5][3] = {{40, 18, 31}, {43, 18, 32}, {46, 19, 33}, {49, 19, 34}, {52, 19, 35}};
	for (const auto &c : swappedCols)
		expectColumnSpan(plain, slopedSwapped, c[0], c[1], c[2], "sloped, swapped");

	Billboard framed = base;
	framed.frameWidth = 8;
	framed.frameLeft = 8;
	expectPixel(renderWith({framed}), 47, 28, Rgba{14, 50, 203, 255}, "frame 8+8");

	expectBox(changedBox(plain, renderWith({spriteRecord(sprite, 40, 52, 56, 52)})), 40, 26, 53, 47, "base below the screen");
	expectBox(changedBox(plain, renderWith({spriteRecord(sprite, 40, 47, 56, 47)})), 40, 24, 54, 47, "base on the last row");
	expectBox(changedBox(plain, renderWith({spriteRecord(sprite, 41, 47, 57, 47)})), 42, 24, 55, 47,
	          "early release, odd anchor");
	expectBox(changedBox(plain, renderWith({spriteRecord(sprite, 41, 36, 57, 36)})), 41, 20, 55, 36, "inline release at 41");
	check(changedBox(plain, renderWith({spriteRecord(sprite, 40, 12, 56, 12)})).empty(),
	      "a sprite on off-map rows is never released");

	/* Terrain occlusion. */
	Image framedSprite(16, 24);
	framedSprite.fill(Rgba{255, 255, 255, 255});
	framedSprite.fillRect(1, 1, 14, 22, Rgba{220, 40, 220, 255});
	const Image occluded = renderWith({spriteRecord(framedSprite, 24, 40, 40, 40)});
	bool hidden = true;
	for (int y = 0; y < 48; ++y)
		for (int x = 24; x <= 31; ++x)
			hidden = hidden && plain.get(x, y) == occluded.get(x, y);
	check(hidden, "columns 24..31 stay behind the block wall");
	for (int x = 32; x <= 37; ++x)
	{
		for (int y = 21; y <= 39; ++y)
			expectPixel(occluded, x, y, Rgba{220, 40, 220, 255}, "occlusion interior");
		expectPixel(occluded, x, 40, Rgba{255, 255, 255, 255}, "occlusion border row");
	}
	expectPixel(occluded, 35, 25, Rgba{220, 40, 220, 255}, "occlusion");
	expectPixel(occluded, 38, 25, Rgba{255, 255, 255, 255}, "occlusion border column");
	expectPixel(occluded, 30, 30, Rgba{128, 240, 50, 255}, "wall intact");

	/* Two sprites, nearest first. */
	Image red(16, 24), blue(16, 24);
	red.fill(Rgba{255, 0, 0, 255});
	blue.fill(Rgba{0, 0, 255, 255});
	const Image pair = renderWith({spriteRecord(red, 40, 40, 56, 40), spriteRecord(blue, 46, 34, 62, 34)});
	bool redOk = true, blueOk = true;
	for (int y = 22; y <= 34; ++y)
		for (int x = 40; x <= 54; ++x)
			redOk = redOk && pair.get(x, y) == (Rgba{255, 0, 0, 255});
	for (int y = 21; y <= 34; ++y)
		for (int x = 55; x <= 60; ++x)
			blueOk = blueOk && pair.get(x, y) == (Rgba{0, 0, 255, 255});
	check(redOk, "near red sprite in front");
	check(blueOk, "far blue sprite beside it");
	Box redBox, blueBox;
	for (int y = 0; y < 48; ++y)
		for (int x = 0; x < 64; ++x)
		{
			Box *box = pair.get(x, y) == (Rgba{255, 0, 0, 255}) ? &redBox
			           : pair.get(x, y) == (Rgba{0, 0, 255, 255}) ? &blueBox : nullptr;
			if (!box)
				continue;
			box->left = std::min(box->left, x);
			box->right = std::max(box->right, x);
			box->top = std::min(box->top, y);
			box->bottom = std::max(box->bottom, y);
		}
	check(redBox.top == 21 && redBox.bottom == 40, fmt("red rows %d..%d, want 21..40", redBox.top, redBox.bottom));
	check(blueBox.top == 19 && blueBox.bottom == 34, fmt("blue rows %d..%d, want 19..34", blueBox.top, blueBox.bottom));
	renderWith({spriteRecord(blue, 46, 34, 62, 34), spriteRecord(red, 40, 40, 56, 40)});
	check(true, "reversed order does not fail");

	/* Six-element form. */
	const Billboard centred = centredBillboard(48, 36, sprite.view(), 0, 0);
	check(centred.leftX == 40 && centred.rightX == 56 && centred.leftRow == 36 && centred.rightRow == 36 &&
	      !centred.swapEnds && centred.frameWidth == 16 && centred.frameLeft == 0,
	      "[0, 48, 36, bitmap, 0, 0] equals [0, 40, 36, 56, 36, 0, bitmap, 0, 0, 16, 0]");
	check(renderWith({centred}).bytes == normal.bytes, "six-element sprite renders like the eleven-element one");

	/* Determinism across frames: leftovers of a previous frame do not leak. */
	Scene s;
	s.prepare();
	s.sprites = {base};
	s.draw();
	const std::vector<uint8_t> first = s.render.bytes;
	s.sprites = {lifted, spriteRecord(red, 10, 44, 26, 44)};
	s.draw();
	s.sprites = {base};
	s.render.fill(Rgba{0, 0, 0, 0});
	s.draw();
	check(s.render.bytes == first, "same input, same frame after other frames");

	/* Capacity. */
	std::vector<Billboard> many;
	for (int k = 0; k < 300; ++k)
		many.push_back(spriteRecord(sprite, (k * 7) % 60, 47 - (k * 37) / 300, (k * 7) % 60 + 16, 47 - (k * 37) / 300));
	renderWith(many);
	check(true, "300 sprites");

	/* Degenerate records are consumed without drawing. */
	Billboard flat = base;
	flat.rightX = flat.leftX;
	check(renderWith({flat}).bytes == plain.bytes, "zero-width base draws nothing");
}

void tc13()
{
	beginCase("TC-13 camera lift, less_cut and o_scr_y");
	for (int mode = 0; mode <= 2; ++mode)
	{
		Scene under;
		under.relief = true;
		under.blockY = 3;
		under.prepare();
		FrameSetup f = under.frame();
		f.cameraMode = mode;
		const int lift = under.draw(f);
		const int want = mode == 2 ? 47 : 28;
		check(lift == want, fmt("block at (1,3), camera_mode %d: v_cam %d, want %d", mode, lift, want));

		Scene inside;
		inside.relief = true;
		inside.prepare();
		FrameSetup g = inside.frame();
		g.cameraMode = mode;
		const int lift2 = inside.draw(g);
		check(lift2 == 28, fmt("block at (1,2), camera_mode %d: v_cam %d, want 28", mode, lift2));
	}

	const Image tc10 = referenceRender();
	Scene shifted;
	shifted.camera.horizonRow = 14;
	shifted.camera.extendedRows = true;
	shifted.tableRows = 96;
	shifted.rowDataWidth = 96;
	shifted.prepare();
	shifted.render.fill(Rgba{1, 2, 3, 4});
	FrameSetup f = shifted.frame();
	f.horizonRow = 14;
	f.extendedRows = true;
	f.screenShift = -12;
	shifted.draw(f);
	int diff = 0;
	for (int y = 0; y < 36; ++y)
		for (int x = 0; x < 64; ++x)
		{
			const Rgba a = shifted.render.get(x, y), b = tc10.get(x, y + 12);
			if (a.a != b.a || (a.a > 0 && !(a == b)))
				++diff;
		}
	check(diff == 0, fmt("shifted image differs from TC-10 in %d pixels", diff));
	bool below = true;
	for (int y = 36; y < 48; ++y)
		for (int x = 0; x < 64; ++x)
			below = below && shifted.render.get(x, y) == (Rgba{1, 2, 3, 4});
	check(below, "rows 36..47 are not modified");
	expectPixel(shifted.render, 20, 3, kTop, "top face moved to rows 3..6");
	expectPixel(shifted.render, 16, 29, Rgba{218, 112, 50, 255}, "wall ends at row 29");
}

/* ---- TC-16: persistence and determinism --------------------------------------------- */

void tc16()
{
	beginCase("TC-16 repeated renders");
	Scene s;
	s.prepare();
	s.draw();
	const std::vector<uint8_t> first = s.render.bytes;
	const std::vector<uint8_t> rowData = s.rowData.bytes;
	s.draw();
	check(s.render.bytes == first, "two consecutive renders are identical");
	check(s.rowData.bytes == rowData, "render_hm7 does not write the row data");
}

/* ---- TC-17: five layers ---------------------------------------------------------------- */

void tc17()
{
	beginCase("TC-17 nb_layers = 5");
	const int layers = 5;
	check(atlasPixelsPerTexel(5) == 3 && atlasPixelsPerTexel(3) == 2 && atlasPixelsPerTexel(8) == 4 &&
	      atlasPixelsPerTexel(1) == 2, "pixels per texel");

	/* Tiles 1..5 opaque, 40 eighths high each; tile 0 flat ground. */
	Image tileset(256, 32), tileHeights(256, 32);
	tileset.fillRect(0, 0, 32, 32, kGround);
	for (int k = 1; k <= 5; ++k)
	{
		tileset.fillRect(32 * k, 0, 32, 32, Rgba{10 * k, 0, 0, 255});
		tileHeights.fillRect(32 * k, 0, 32, 32, Rgba{40, 40, 40, 255});
	}
	TileArt art;
	art.tileset = tileset.view();
	art.tileHeights = tileHeights.view();
	TileStack stacks[2];
	stacks[0].slot = 0;
	stacks[0].layerIds[0] = 384;
	stacks[0].shrubLayer = 5;
	stacks[1].slot = 1;
	for (int l = 0; l < 5; ++l)
		stacks[1].layerIds[l] = 385 + l;
	stacks[1].shrubLayer = 2;
	Image atlas(8 * 32 * 3, 32);
	composeTileAtlas(atlas.view(), art, stacks, 2, layers);
	const uint8_t *texel = atlas.px((32 + 3) * 3, 3);
	check(texel[3] == 255 && texel[0] == 50, "colour of the top layer wins");
	check(texel[4] == 40 && texel[5] == 40 && texel[6] == 40 && texel[7] == 40 && texel[8] == 40 && texel[9] == 2,
	      "heights in metadata bytes 0..4, shrub in byte 5");

	/* One wall texture per layer, each a solid colour in all four strips. */
	Image wallAtlas(160, 32 * 6);
	std::vector<Image> textures;
	std::vector<WallSkin> skins;
	textures.reserve(5);
	for (int l = 0; l < 5; ++l)
	{
		textures.push_back(Image(160, 32));
		textures.back().fillRect(0, 0, 32, 32, Rgba{255, 0, 0, 255});
		textures.back().fillRect(32, 0, 128, 32, Rgba{0, 40 * (l + 1), 7, 255});
		WallSkin skin;
		skin.band = l + 1;
		skin.tileValue = 385 + l;
		skin.texture = textures.back().view();
		skins.push_back(skin);
	}
	composeWallAtlas(wallAtlas.view(), ImageView(), skins.data(), skins.size());

	Table cells(4 * 6, 4, 1);
	cells.at(6 * 1, 2) = 1;
	for (int l = 0; l < 5; ++l)
		cells.at(6 * 1 + 1 + l, 2) = static_cast<int16_t>(l + 1);

	Image pattern(1, 1);
	Table heights(256, 192, 1);
	bakeHeightField(heights.view(), pattern.view(), atlas.view(), cells.view(), layers);
	check(heights.at(2 * 40, 70) == 200, fmt("total height %d, want 200", heights.at(2 * 40, 70)));
	check(heights.cells[static_cast<size_t>(2 * 128 * 128 + 70 * 128 + 40)] == 80, "standable height (shrub 2)");
	castTerrainLight(heights.view());

	Table projection(64, 48, 2);
	Image rowData(64, 3);
	projectRows(projection.view(), rowData.view(), referenceCamera());

	Image render(64, 48);
	FrameSetup f;
	f.target = render.view();
	f.projection = projection.view();
	f.rowData = rowData.view();
	f.heights = heights.view();
	f.atlas = atlas.view();
	f.cells = cells.view();
	f.wallAtlas = wallAtlas.view();
	f.endColumn = 64;
	f.endRow = 48;
	f.horizonRow = 10;
	f.scrollX = 16;
	f.layers = layers;
	FrameRenderer renderer;
	renderer.render(f);

	/* Walking down a wall column, the layers appear top (4) to bottom (0),
	 * each band as tall as the others within a row of rounding. */
	const int x = 16;
	std::vector<int> order, runs;
	for (int y = 0; y < 48; ++y)
	{
		const Rgba c = render.get(x, y);
		if (c.a != 255 || c.b != 7)
			continue;
		const int layer = c.g / 40 - 1;
		if (order.empty() || order.back() != layer)
		{
			order.push_back(layer);
			runs.push_back(0);
		}
		++runs.back();
	}
	check(order == (std::vector<int>{4, 3, 2, 1, 0}), fmt("wall layer order has %zu bands", order.size()));
	if (!runs.empty())
	{
		const int lo = *std::min_element(runs.begin(), runs.end());
		const int hi = *std::max_element(runs.begin(), runs.end());
		check(hi - lo <= 1, fmt("band heights %d..%d", lo, hi));
	}
}

/* ---- TC-20: robustness --------------------------------------------------------------------- */

int fuzz(int rounds)
{
	beginCase("TC-20 fuzzing");
	std::mt19937 rng(20261016);
	auto pick = [&](int lo, int hi) { return std::uniform_int_distribution<int>(lo, hi)(rng); };
	auto wild = [&]() {
		switch (pick(0, 5))
		{
		case 0: return pick(-40000, 40000);
		case 1: return pick(-3, 3);
		case 2: return static_cast<int>(rng());
		default: return pick(-600, 600);
		}
	};
	const auto start = std::chrono::steady_clock::now();
	double slowest = 0;
	FrameRenderer renderer;
	for (int round = 0; round < rounds; ++round)
	{
		const auto t0 = std::chrono::steady_clock::now();
		const int layers = pick(0, 10);
		Image render(pick(1, 70), pick(1, 60));
		Table projection(pick(1, 70), pick(1, 130), pick(1, 2));
		Image rowData(pick(1, 140), pick(1, 3));
		Table heights(pick(1, 300), pick(1, 200), 1);
		Image atlas(pick(1, 800), pick(1, 70));
		Table cells(pick(1, 30), pick(1, 6), 1);
		Image walls(pick(1, 170), pick(1, 100));
		Image pattern(pick(1, 4), pick(1, 4));
		Image tileset(pick(1, 300), pick(1, 80));
		Image tileHeights(pick(1, 300), pick(1, 80));
		Image faces(pick(1, 260), pick(1, 200));
		for (auto *img : {&render, &rowData, &atlas, &walls, &pattern, &tileset, &tileHeights, &faces})
			for (auto &b : img->bytes)
				b = static_cast<uint8_t>(rng());
		for (auto *t : {&projection, &heights, &cells})
			for (auto &c : t->cells)
				c = static_cast<int16_t>(pick(0, 3) == 0 ? static_cast<int>(rng()) : pick(-40, 300));

		TileArt art;
		art.tileset = tileset.view();
		art.tileHeights = tileHeights.view();
		art.autotileColour[pick(0, 6)] = faces.view();
		art.autotileHeights[pick(0, 6)] = pattern.view();
		std::vector<TileStack> stacks(static_cast<size_t>(pick(0, 6)));
		for (auto &st : stacks)
		{
			st.slot = wild();
			for (int &id : st.layerIds)
				id = pick(0, 2) ? pick(0, 900) : wild();
			st.shrubLayer = wild();
		}
		composeTileAtlas(atlas.view(), art, stacks.data(), stacks.size(), layers);
		recolourTileAtlas(atlas.view(), art, stacks.data(), stacks.size(), layers);
		std::vector<WallSkin> skins(static_cast<size_t>(pick(0, 4)));
		for (auto &sk : skins)
		{
			sk.band = pick(0, 1) ? pick(-2, 5) : wild();
			sk.tileValue = pick(0, 1) ? pick(-100, 900) : wild();
			sk.texture = pick(0, 3) ? tileset.view() : ImageView();
			sk.frameCount = pick(-2, 4);
			sk.frameIndex = wild();
		}
		composeWallAtlas(walls.view(), faces.view(), skins.data(), skins.size());
		bakeHeightField(heights.view(), pattern.view(), atlas.view(), cells.view(), layers);
		castTerrainLight(heights.view());

		ProjectionSetup cam;
		cam.tiltCos = wild();
		cam.tiltSin = wild();
		cam.altitude = wild();
		cam.pivotRow = wild();
		cam.spreadSlope = wild();
		cam.spreadOffset = wild();
		cam.horizonRow = pick(-50, 150);
		cam.turnCos = wild();
		cam.turnSin = wild();
		cam.eyeDistance = wild();
		cam.zoom = wild();
		cam.firstColumn = pick(-20, 80);
		cam.firstRow = pick(-20, 80);
		cam.endRow = pick(0, 1) ? pick(-20, 150) : wild();
		cam.extendedRows = pick(0, 1) != 0;
		projectRows(projection.view(), rowData.view(), cam);

		std::vector<Image> spriteImages(static_cast<size_t>(pick(0, 8)));
		std::vector<Billboard> sprites;
		for (auto &img : spriteImages)
		{
			img = Image(pick(1, 40), pick(1, 60));
			for (auto &b : img.bytes)
				b = static_cast<uint8_t>(rng());
			Billboard b;
			b.leftX = pick(0, 1) ? pick(-80, 120) : wild();
			b.rightX = pick(0, 1) ? b.leftX + pick(-5, 40) : wild();
			b.leftRow = pick(0, 1) ? pick(-80, 200) : wild();
			b.rightRow = pick(0, 1) ? b.leftRow + pick(-20, 20) : wild();
			b.swapEnds = pick(0, 1) != 0;
			b.image = img.view();
			b.lift = pick(0, 1) ? pick(-200, 400) : wild();
			b.blend = pick(-1, 3);
			b.frameWidth = pick(0, 1) ? img.w : wild();
			b.frameLeft = pick(0, 1) ? pick(-5, 5) : wild();
			sprites.push_back(b);
		}

		FrameSetup f;
		f.target = render.view();
		f.projection = projection.view();
		f.rowData = rowData.view();
		f.heights = heights.view();
		f.atlas = atlas.view();
		f.cells = cells.view();
		f.wallAtlas = walls.view();
		f.wrapX = pick(0, 1) != 0;
		f.wrapY = pick(0, 1) != 0;
		f.cameraMode = pick(-1, 3);
		f.extendedRows = pick(0, 1) != 0;
		f.keepLastRow = pick(0, 1) != 0;
		f.firstColumn = pick(-30, 80);
		f.endColumn = pick(-10, 90);
		f.firstRow = pick(-30, 80);
		f.endRow = pick(0, 1) ? pick(-10, 150) : wild();
		f.horizonRow = pick(-50, 150);
		f.scrollX = wild();
		f.scrollY = wild();
		f.columnFilter = pick(-1, 3);
		f.screenShift = pick(0, 1) ? pick(-60, 30) : wild();
		f.layers = layers;
		f.stacking = pick(0, 1) ? WallStacking::FromTop : WallStacking::FromBottom;
		f.billboards = sprites.data();
		f.billboardCount = sprites.size();
		renderer.render(f);

		Image zoomDst(pick(1, 50), pick(1, 50));
		resampleImage(zoomDst.view(), tileset.view(), pick(0, 1) != 0);
		fadeAlpha(render.view(), wild());

		const double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
		slowest = std::max(slowest, ms);
	}
	const double total = std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
	check(slowest < 1000.0, fmt("slowest round %.1f ms", slowest));
	std::printf("fuzz: %d rounds in %.2f s, slowest %.2f ms\n", rounds, total, slowest);
	return 0;
}

/* ---- TC-21: performance ------------------------------------------------------------------- */

struct Stats
{
	double median, p95;
};

Stats summarise(std::vector<double> samples)
{
	std::sort(samples.begin(), samples.end());
	Stats s;
	s.median = samples[samples.size() / 2];
	s.p95 = samples[std::min(samples.size() - 1, samples.size() * 95 / 100)];
	return s;
}

void perf()
{
	beginCase("TC-21 performance (host)");
	using clock = std::chrono::steady_clock;
	auto ms = [](clock::time_point a, clock::time_point b) {
		return std::chrono::duration<double, std::milli>(b - a).count();
	};
	std::mt19937 rng(42);

	/* 50x50 cells (1600x1600 map pixels), a tall block every ~6 cells. */
	const int cellsW = 50, cellsH = 50, layers = 3;
	Image tileset(256, 64), tileHeights(256, 64);
	tileset.fillRect(0, 0, 32, 32, kGround);
	tileset.fillRect(32, 0, 32, 32, kTop);
	tileHeights.fillRect(32, 0, 32, 32, Rgba{255, 255, 255, 255});
	TileArt art;
	art.tileset = tileset.view();
	art.tileHeights = tileHeights.view();
	TileStack stacks[2];
	stacks[0].slot = 0;
	stacks[0].layerIds[0] = 384;
	stacks[0].shrubLayer = 3;
	stacks[1].slot = 1;
	stacks[1].layerIds[0] = 385;
	stacks[1].shrubLayer = 3;
	Image atlas(512, 32);
	composeTileAtlas(atlas.view(), art, stacks, 2, layers);

	Image wallTexture(160, 32);
	wallTexture.fillRect(0, 0, 32, 32, Rgba{255, 0, 0, 255});
	wallTexture.fillRect(32, 0, 128, 32, Rgba{90, 90, 120, 255});
	Image wallAtlas(160, 64);
	WallSkin skin;
	skin.band = 1;
	skin.tileValue = 385;
	skin.texture = wallTexture.view();
	composeWallAtlas(wallAtlas.view(), ImageView(), &skin, 1);

	Table cells(4 * cellsW, cellsH, 1);
	for (int cy = 0; cy < cellsH; ++cy)
		for (int cx = 0; cx < cellsW; ++cx)
			if ((cx * 7 + cy * 3) % 6 == 0 && (cx + cy) % 2 == 0)
			{
				cells.at(4 * cx, cy) = 1;
				cells.at(4 * cx + 1, cy) = 1;
			}

	Image pattern(32, 32);
	for (auto &b : pattern.bytes)
		b = static_cast<uint8_t>(rng() % 120);
	Table heights(2 * 32 * cellsW, 32 * cellsH * 3 / 2, 1);

	const auto t0 = clock::now();
	bakeHeightField(heights.view(), pattern.view(), atlas.view(), cells.view(), layers);
	const auto t1 = clock::now();
	castTerrainLight(heights.view());
	const auto t2 = clock::now();

	/* The reference camera scaled ten times, rotated 30 degrees. */
	ProjectionSetup cam;
	cam.tiltCos = 1024;
	cam.tiltSin = 1774;
	cam.altitude = 1200;
	cam.pivotRow = 240;
	cam.spreadSlope = 318;
	cam.spreadOffset = -21211;
	cam.horizonRow = 100;
	cam.turnCos = 1774;
	cam.turnSin = 1024;
	cam.eyeDistance = 900;
	cam.zoom = 4096;
	cam.endColumn = 640;
	cam.endRow = 480;
	Table projection(640, 480, 2);
	Image rowData(640, 3);
	rowData.set(0, 0, Rgba{60, 70, 90, 255});
	std::vector<double> computeTimes;
	for (int i = 0; i < 50; ++i)
	{
		const auto a = clock::now();
		projectRows(projection.view(), rowData.view(), cam);
		computeTimes.push_back(ms(a, clock::now()));
	}

	std::vector<Image> spriteImages(64, Image(32, 48));
	for (auto &img : spriteImages)
		for (int y = 0; y < 48; ++y)
			for (int x = 0; x < 32; ++x)
				img.set(x, y, (x > 4 && x < 27 && y > 2) ? Rgba{200, 120, 80, 255} : Rgba{0, 0, 0, 0});

	Image render(640, 480);
	FrameRenderer renderer;
	std::vector<double> frameTimes;
	for (int frame = 0; frame < 240; ++frame)
	{
		std::vector<Billboard> sprites;
		for (int k = 0; k < 64; ++k)
		{
			Billboard b;
			const int foot = 470 - k * 5;
			b.leftX = 20 + (k * 97 + frame) % 580;
			b.rightX = b.leftX + 32;
			b.leftRow = foot;
			b.rightRow = foot;
			b.image = spriteImages[static_cast<size_t>(k)].view();
			b.frameWidth = 32;
			b.blend = k % 5 == 0 ? 1 : 0;
			sprites.push_back(b);
		}
		FrameSetup f;
		f.target = render.view();
		f.projection = projection.view();
		f.rowData = rowData.view();
		f.heights = heights.view();
		f.atlas = atlas.view();
		f.cells = cells.view();
		f.wallAtlas = wallAtlas.view();
		f.endColumn = 640;
		f.endRow = 480;
		f.horizonRow = 100;
		f.scrollX = 400 + frame;
		f.scrollY = 300;
		f.cameraMode = 2;
		f.layers = layers;
		f.billboards = sprites.data();
		f.billboardCount = sprites.size();
		const auto a = clock::now();
		renderer.render(f);
		frameTimes.push_back(ms(a, clock::now()));
	}
	frameTimes.erase(frameTimes.begin(), frameTimes.begin() + 20); /* warm-up */

	const Stats render640 = summarise(frameTimes);
	const Stats compute = summarise(computeTimes);
	const double heightmap = ms(t0, t1), lighting = ms(t1, t2);
	std::printf("perf: render_hm7 640x480, 64 sprites: median %.3f ms, p95 %.3f ms\n", render640.median, render640.p95);
	std::printf("perf: compute_m7 640x480: median %.3f ms\n", compute.median);
	std::printf("perf: draw_heightmap %.1f ms + apply_lighting %.1f ms (1600x1600)\n", heightmap, lighting);
	std::printf("perf: own memory for 640x480: %zu bytes of sprite ink + %zu of column state\n",
	            static_cast<size_t>(640 * 480) * sizeof(FrameRenderer::Ink), static_cast<size_t>(640) * sizeof(int32_t));
	/* Budgets of R54/R55 are for an A15 iPhone; a desktop host must meet
	 * them with room to spare. */
	check(render640.median <= 4.0 && render640.p95 <= 8.0, "render budget");
	check(compute.median <= 3.0, "compute budget");
	check(heightmap + lighting <= 250.0, "map preparation budget");
	check(sizeof(FrameRenderer::Ink) == 8, "8 bytes of ink per pixel");
}

int report()
{
	int failed = 0;
	for (const CaseLog &c : g_cases)
	{
		std::printf("%-58s %s  %3d checks  tolerance %s\n", c.name.c_str(), c.failures ? "FAIL" : "PASS",
		            c.checks, c.tolerance.c_str());
		if (c.failures)
			++failed;
	}
	std::printf("%s: %d of %zu cases failed\n", failed ? "FAILED" : "OK", failed, g_cases.size());
	return failed ? 1 : 0;
}

} // namespace

int main(int argc, char **argv)
{
	const std::string mode = argc > 1 ? argv[1] : "accept";
	if (mode == "fuzz")
	{
		fuzz(argc > 2 ? std::atoi(argv[2]) : 2000);
		return report();
	}
	if (mode == "perf")
	{
		perf();
		return report();
	}
	tc01();
	tc02();
	tc03();
	tc04();
	tc05();
	tc06();
	tc07();
	tc08();
	tc09();
	tc10();
	tc11();
	tc12();
	tc13();
	tc16();
	tc17();
	return report();
}
