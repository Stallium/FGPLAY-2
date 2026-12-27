/*
** perspective-binding.cpp
**
** Ruby face of the perspective map renderer (src/perspective).
**
** Some RPG Maker XP games draw tilted, rotating "Mode 7" world maps through
** a Ruby module named HM7 whose helpers pass object ids to a Windows DLL.
** The engine cannot load that DLL, so it provides the nine operations
** itself as module functions of HM7::Native, taking the real Bitmap, Table,
** Array and Hash objects. scripts/postload/perspective_map_bridge.rb points
** the game's helpers at them; nothing happens in games without that script.
** The module and function names are the game-facing contract and must not
** change.
**
** Calling rules shared by every function:
**  - a wrong number of arguments raises ArgumentError and changes nothing;
**  - an absent or unusable Bitmap or Table (nil, the 0 the scripts use as a
**    placeholder, another kind of object, a disposed bitmap, a table with
**    an empty dimension) makes the call return its usual value silently;
**  - integers: Integer as is, true is 1, false and nil take the default,
**    Float is truncated toward zero, anything else raises TypeError;
**  - arrays shorter than expected read their defaults;
**  - the optional last argument of draw_heightmap, draw_map_tileset,
**    refresh_map_tileset and render_hm7 is the tile layer count (1..8,
**    default 3) of later script versions.
**
** CPU and GPU copies of bitmaps: the pixel work runs on each bitmap's CPU
** shadow, fetched (read back from the GPU) at most once per call and only
** when the bitmap has none yet. Only bitmaps the GPU shows are uploaded
** afterwards: the frame (render_hm7), and the targets of apply_opacity and
** apply_zoom. The tile atlas, wall atlas and row data are read only by this
** code; their shadows stay the authoritative copy and are never uploaded.
*/

#include "binding-util.h"
#include "binding-types.h"
#include "bitmap.h"
#include "table.h"
#include "sharedstate.h"
#include "graphics.h"
#include "exception.h"
#include "app_bridge.h"

#include "../src/perspective/perspective-core.h"
#include "../src/perspective/perspective-math.h"

#include <SDL_surface.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <string>
#include <vector>

using namespace perspective;

namespace
{

/* HM7::Native, kept to read WALL_LAYER_MODE on every frame. */
VALUE s_nativeModule = Qnil;

void warnOnce(bool &said, const char *message)
{
	if (said)
		return;
	said = true;
	mkxp_debugLog("HM7-WARN", "perspective-binding.cpp", message);
}

/* ---- Argument conversion ------------------------------------------------- */

int32_t intArg(VALUE v, int32_t fallback)
{
	if (FIXNUM_P(v))
		return wrap::fromBits(static_cast<uint32_t>(static_cast<unsigned long>(FIX2LONG(v))));
	if (v == Qtrue)
		return 1;
	if (NIL_P(v) || v == Qfalse)
		return fallback;

	double real = 0;
	switch (TYPE(v))
	{
	case T_FLOAT:
		real = RFLOAT_VALUE(v);
		break;
	case T_BIGNUM:
		real = rb_big2dbl(v);
		break;
	default:
		rb_raise(rb_eTypeError, "expected an Integer, got %s", rb_obj_classname(v));
	}
	if (std::isnan(real))
		return 0;
	real = std::trunc(real);
	if (real >= 2147483647.0)
		return 2147483647;
	if (real <= -2147483648.0)
		return -2147483647 - 1;
	return static_cast<int32_t>(real);
}

bool isArray(VALUE v)
{
	return !SPECIAL_CONST_P(v) && TYPE(v) == T_ARRAY;
}

bool isHash(VALUE v)
{
	return !SPECIAL_CONST_P(v) && TYPE(v) == T_HASH;
}

bool isInteger(VALUE v)
{
	return FIXNUM_P(v) || (!SPECIAL_CONST_P(v) && TYPE(v) == T_BIGNUM);
}

long arrayLength(VALUE ary)
{
	return isArray(ary) ? RARRAY_LEN(ary) : 0;
}

/* Element `index` of an Array, nil when absent or when `ary` is no Array. */
VALUE element(VALUE ary, long index)
{
	return index < arrayLength(ary) ? rb_ary_entry(ary, index) : Qnil;
}

int32_t intAt(VALUE ary, long index, int32_t fallback)
{
	return intArg(element(ary, index), fallback);
}

int32_t layersArg(int argc, VALUE *argv, int position)
{
	return clampLayerCount(argc > position ? intArg(argv[position], kDefaultLayerCount)
	                                       : kDefaultLayerCount);
}

/* ---- Bitmaps and Tables -------------------------------------------------- */

#if RAPI_FULL <= 187
bool kindOf(VALUE v, const char *className)
{
	if (TYPE(v) != T_DATA)
		return false;
	const VALUE klass = rb_const_get(rb_cObject, rb_intern(className));
	return RTEST(rb_obj_is_kind_of(v, klass));
}
#endif

Bitmap *bitmapArg(VALUE v)
{
	if (SPECIAL_CONST_P(v))
		return nullptr;
#if RAPI_FULL > 187
	if (!rb_typeddata_is_kind_of(v, &BitmapType))
		return nullptr;
#else
	if (!kindOf(v, BitmapType))
		return nullptr;
#endif
	Bitmap *b = getPrivateDataNoRaise<Bitmap>(v);
	return (b && !b->isDisposed()) ? b : nullptr;
}

Table *tableArg(VALUE v)
{
	if (SPECIAL_CONST_P(v))
		return nullptr;
#if RAPI_FULL > 187
	if (!rb_typeddata_is_kind_of(v, &TableType))
		return nullptr;
#else
	if (!kindOf(v, TableType))
		return nullptr;
#endif
	return getPrivateDataNoRaise<Table>(v);
}

TableView tableView(Table *t)
{
	TableView view;
	if (!t || t->xSize() <= 0 || t->ySize() <= 0 || t->zSize() <= 0)
		return view;
	view.cells = &t->at(0, 0, 0);
	view.xs = t->xSize();
	view.ys = t->ySize();
	view.zs = t->zSize();
	return view;
}

/* The CPU pixels of a bitmap: its mega surface when it is larger than a
 * GPU texture, otherwise its shadow surface, read back from the GPU only
 * if it has none yet. An empty view when neither can be had. */
ImageView pixelsOf(Bitmap *b)
{
	static bool saidReadback = false;
	static bool saidFormat = false;
	if (!b)
		return ImageView();

	SDL_Surface *surface = b->megaSurface();
	if (!surface)
		surface = b->surface();
	if (!surface)
	{
		try
		{
			GFX_GUARD_EXC(b->getPixel(0, 0););
		}
		catch (const Exception &)
		{
			warnOnce(saidReadback, "a bitmap could not be read back (animated?); it is skipped");
			return ImageView();
		}
		surface = b->surface();
	}
	if (!surface || !surface->pixels)
		return ImageView();

	const SDL_PixelFormat *format = surface->format;
	if (format->BytesPerPixel != 4 || format->Rmask != 0x000000FFu || format->Amask != 0xFF000000u)
	{
		warnOnce(saidFormat, "a bitmap is not stored as 8-bit RGBA; it is skipped");
		return ImageView();
	}

	ImageView view;
	view.pixels = static_cast<uint8_t *>(surface->pixels);
	view.width = surface->w;
	view.height = surface->h;
	view.pitch = surface->pitch;
	return view;
}

/* Sends the whole CPU copy of a displayed bitmap to its texture, keeping
 * the CPU copy (no read-back next time). Mega surfaces have no texture. */
void publish(Bitmap *b)
{
	GFX_GUARD_EXC(b->uploadCPURect(0, 0, b->width(), b->height()););
}

/* Scratch lists reused from call to call, so that steady-state frames do
 * not allocate. */
struct Scratch
{
	std::vector<TileStack> stacks;
	std::vector<WallSkin> skins;
	std::vector<Bitmap *> skinBitmaps;
	std::vector<Billboard> billboards;
	std::vector<Bitmap *> billboardBitmaps;
	std::vector<uint8_t> billboardCentred; /* six-element form: leftX is the centre */
	std::vector<uint8_t> zoomSource;
	FrameRenderer renderer;
};

Scratch &scratch()
{
	/* Freed with the binding image, so a session that unloads its Ruby
	 * framework does not keep the sprite ink layer alive. */
	static Scratch instance;
	return instance;
}

/* Collects { Integer => Array } pairs of a Hash; other pairs are skipped. */
template <typename Visit>
void eachIntegerEntry(VALUE hash, Visit visit)
{
	if (!isHash(hash))
		return;
	const VALUE keys = rb_funcall(hash, rb_intern("keys"), 0);
	const long count = arrayLength(keys);
	for (long i = 0; i < count; ++i)
	{
		const VALUE key = rb_ary_entry(keys, i);
		if (!isInteger(key))
			continue;
		const VALUE value = rb_hash_aref(hash, key);
		if (!isArray(value))
			continue;
		visit(intArg(key, 0), value);
	}
}

void collectTileStacks(VALUE hash, int32_t layers, std::vector<TileStack> &out)
{
	out.clear();
	eachIntegerEntry(hash, [&](int32_t slot, VALUE layout) {
		TileStack stack;
		stack.slot = slot;
		for (int32_t layer = 0; layer < layers; ++layer)
			stack.layerIds[layer] = intAt(layout, layer, 0);
		stack.shrubLayer = intAt(layout, layers, 0);
		out.push_back(stack);
	});
}

/* auto_tilesets: seven colour sheets, then their seven height sheets. */
void autotileArt(VALUE sheets, TileArt &art)
{
	for (int k = 0; k < 7; ++k)
	{
		art.autotileColour[k] = pixelsOf(bitmapArg(element(sheets, k)));
		art.autotileHeights[k] = pixelsOf(bitmapArg(element(sheets, 7 + k)));
	}
}

WallStacking wallStacking()
{
	static const ID modeName = rb_intern("WALL_LAYER_MODE");
	if (NIL_P(s_nativeModule) || !rb_const_defined_at(s_nativeModule, modeName))
		return WallStacking::FromTop;
	const VALUE mode = rb_const_get_at(s_nativeModule, modeName);
	if (!SYMBOL_P(mode))
		return WallStacking::FromTop;
	const ID id = SYM2ID(mode);
	if (id == rb_intern("bottom_cumulative") || id == rb_intern("v1_4") ||
	    id == rb_intern("reference"))
		return WallStacking::FromBottom;
	return WallStacking::FromTop;
}

} // namespace

/* ---- HM7::Native ---------------------------------------------------------- */

/* apply_opacity(bitmap, opacity) -> nil */
RB_METHOD_GUARD(perspectiveApplyOpacity)
{
	RB_UNUSED_PARAM;
	rb_error_arity(argc, 2, 2);
	const int32_t opacity = intArg(argv[1], 0);
	Bitmap *bitmap = bitmapArg(argv[0]);
	const ImageView pixels = pixelsOf(bitmap);
	if (!pixels.present())
		return Qnil;
	fadeAlpha(pixels, opacity);
	publish(bitmap);
	return Qnil;
}
RB_METHOD_GUARD_END

/* apply_zoom(dst, src, smooth) -> nil */
RB_METHOD_GUARD(perspectiveApplyZoom)
{
	RB_UNUSED_PARAM;
	rb_error_arity(argc, 3, 3);
	const bool smooth = RTEST(argv[2]);
	Bitmap *dst = bitmapArg(argv[0]);
	Bitmap *src = bitmapArg(argv[1]);
	const ImageView to = pixelsOf(dst);
	ImageView from = pixelsOf(src);
	if (!to.present() || !from.present())
		return Qnil;
	if (dst == src)
	{
		/* Resampling a bitmap onto itself reads from a copy. */
		std::vector<uint8_t> &copy = scratch().zoomSource;
		copy.resize(static_cast<size_t>(from.pitch) * static_cast<size_t>(from.height));
		std::memcpy(copy.data(), from.pixels, copy.size());
		from.pixels = copy.data();
	}
	resampleImage(to, from, smooth);
	publish(dst);
	return Qnil;
}
RB_METHOD_GUARD_END

/* apply_lighting(heightmap) -> nil */
RB_METHOD_GUARD(perspectiveApplyLighting)
{
	RB_UNUSED_PARAM;
	rb_error_arity(argc, 1, 1);
	Table *heights = tableArg(argv[0]);
	const TableView view = tableView(heights);
	if (!view.present())
		return Qnil;
	castTerrainLight(view);
	heights->modified();
	return Qnil;
}
RB_METHOD_GUARD_END

/* compute_m7(datatable, lightline, params) -> 0 */
RB_METHOD_GUARD(perspectiveComputeM7)
{
	RB_UNUSED_PARAM;
	rb_error_arity(argc, 3, 3);
	const VALUE params = argv[2];

	int32_t given[11];
	for (long i = 0; i < 11; ++i)
		given[i] = intAt(params, i, 0);
	/* Positions 11..15 exist only in the sixteen-element form; shorter
	 * arrays (twelve elements in early scripts) use the defaults. */
	const bool extended = arrayLength(params) >= 16;
	int32_t extra[5] = {0, 0, 0, 0, 0};
	bool extraGiven[5] = {false, false, false, false, false};
	if (extended)
		for (long i = 0; i < 5; ++i)
		{
			const VALUE v = element(params, 11 + i);
			extraGiven[i] = !NIL_P(v) && v != Qfalse;
			extra[i] = intArg(v, 0);
		}

	Table *table = tableArg(argv[0]);
	const TableView tableCells = tableView(table);
	const ImageView rowData = pixelsOf(bitmapArg(argv[1]));
	if (!tableCells.present() || !rowData.present())
		return INT2FIX(0);

	ProjectionSetup setup;
	setup.tiltCos = given[0];
	setup.tiltSin = given[1];
	setup.altitude = given[2];
	setup.pivotRow = given[3];
	setup.spreadSlope = given[4];
	setup.spreadOffset = given[5];
	setup.horizonRow = given[6];
	setup.turnCos = given[7];
	setup.turnSin = given[8];
	setup.eyeDistance = given[9];
	setup.zoom = given[10];
	setup.firstColumn = extraGiven[0] ? extra[0] : 0;
	setup.endColumn = extraGiven[1] ? extra[1] : rowData.width;
	setup.firstRow = extraGiven[2] ? extra[2] : 0;
	setup.endRow = extraGiven[3] ? extra[3] : tableCells.ys;
	setup.extendedRows = extraGiven[4] && extra[4] != 0;

	projectRows(tableCells, rowData, setup);
	table->modified();
	return INT2FIX(0);
}
RB_METHOD_GUARD_END

/* draw_heightmap(heightmap, heightpattern, map_tileset, tilemap_data[, layers]) -> 0 */
RB_METHOD_GUARD(perspectiveDrawHeightmap)
{
	RB_UNUSED_PARAM;
	rb_error_arity(argc, 4, 5);
	const int32_t layers = layersArg(argc, argv, 4);
	Table *heights = tableArg(argv[0]);
	const TableView heightCells = tableView(heights);
	const TableView cells = tableView(tableArg(argv[3]));
	if (!heightCells.present() || !cells.present())
		return INT2FIX(0);
	const ImageView pattern = pixelsOf(bitmapArg(argv[1]));
	const ImageView atlas = pixelsOf(bitmapArg(argv[2]));
	if (!pattern.present() || !atlas.present())
		return INT2FIX(0);

	bakeHeightField(heightCells, pattern, atlas, cells, layers);
	heights->modified();
	return INT2FIX(0);
}
RB_METHOD_GUARD_END

/* draw_textureset(textures, colormap, texture_auto) -> 0 */
RB_METHOD_GUARD(perspectiveDrawTextureset)
{
	RB_UNUSED_PARAM;
	rb_error_arity(argc, 3, 3);
	Scratch &work = scratch();
	work.skins.clear();
	work.skinBitmaps.clear();
	eachIntegerEntry(argv[0], [&](int32_t band, VALUE entry) {
		WallSkin skin;
		skin.band = band;
		skin.tileValue = intAt(entry, 0, 0);
		skin.frameCount = intAt(entry, 2, 1);
		skin.frameIndex = intAt(entry, 3, 0);
		work.skins.push_back(skin);
		work.skinBitmaps.push_back(bitmapArg(element(entry, 1)));
	});

	const ImageView wallAtlas = pixelsOf(bitmapArg(argv[1]));
	if (!wallAtlas.present())
		return INT2FIX(0);
	const ImageView faces = pixelsOf(bitmapArg(argv[2]));
	for (size_t i = 0; i < work.skins.size(); ++i)
		work.skins[i].texture = pixelsOf(work.skinBitmaps[i]);

	composeWallAtlas(wallAtlas, faces, work.skins.data(), work.skins.size());
	return INT2FIX(0);
}
RB_METHOD_GUARD_END

/* draw_map_tileset(map_tileset, tileset, heightset, tilemap_hash, auto_tilesets[, layers]) -> 0 */
RB_METHOD_GUARD(perspectiveDrawMapTileset)
{
	RB_UNUSED_PARAM;
	rb_error_arity(argc, 5, 6);
	const int32_t layers = layersArg(argc, argv, 5);
	Scratch &work = scratch();
	collectTileStacks(argv[3], layers, work.stacks);

	const ImageView atlas = pixelsOf(bitmapArg(argv[0]));
	TileArt art;
	art.tileset = pixelsOf(bitmapArg(argv[1]));
	art.tileHeights = pixelsOf(bitmapArg(argv[2]));
	if (!atlas.present() || !art.tileset.present() || !art.tileHeights.present())
		return INT2FIX(0);
	autotileArt(argv[4], art);

	composeTileAtlas(atlas, art, work.stacks.data(), work.stacks.size(), layers);
	return INT2FIX(0);
}
RB_METHOD_GUARD_END

/* refresh_map_tileset(map_tileset, tileset, tilemap_hash, auto_tilesets[, layers]) -> 0 */
RB_METHOD_GUARD(perspectiveRefreshMapTileset)
{
	RB_UNUSED_PARAM;
	rb_error_arity(argc, 4, 5);
	const int32_t layers = layersArg(argc, argv, 4);
	Scratch &work = scratch();
	collectTileStacks(argv[2], layers, work.stacks);

	const ImageView atlas = pixelsOf(bitmapArg(argv[0]));
	TileArt art;
	art.tileset = pixelsOf(bitmapArg(argv[1]));
	if (!atlas.present() || !art.tileset.present())
		return INT2FIX(0);
	autotileArt(argv[3], art);

	recolourTileAtlas(atlas, art, work.stacks.data(), work.stacks.size(), layers);
	return INT2FIX(0);
}
RB_METHOD_GUARD_END

/* render_hm7(params, vars, surfaces[, layers]) -> v_cam */
RB_METHOD_GUARD(perspectiveRenderHM7)
{
	RB_UNUSED_PARAM;
	rb_error_arity(argc, 3, 4);
	const int32_t layers = layersArg(argc, argv, 3);
	const VALUE params = argv[0];
	const VALUE vars = argv[1];
	const VALUE surfaces = argv[2];

	FrameSetup frame;
	frame.wrapX = intAt(params, 7, 0) != 0;
	frame.wrapY = intAt(params, 8, 0) != 0;
	frame.cameraMode = intAt(params, 9, 0);
	/* Position 10 is a scratch bitmap of the script; it is not used. */
	frame.extendedRows = intAt(params, 11, 0) != 0;
	frame.keepLastRow = intAt(params, 12, 0) != 0;
	frame.firstColumn = intAt(params, 13, 0);
	frame.endColumn = intAt(params, 14, 0);
	frame.firstRow = intAt(params, 15, 0);
	frame.endRow = intAt(params, 16, 0);
	frame.horizonRow = intAt(vars, 0, 0);
	frame.scrollX = intAt(vars, 1, 0);
	frame.scrollY = intAt(vars, 2, 0);
	frame.columnFilter = intAt(vars, 3, 0);
	frame.screenShift = intAt(vars, 4, 0);
	frame.layers = layers;
	frame.stacking = wallStacking();

	/* Sprites, nearest first: [type, xA, yA, xB, yB, swap, bitmap, lift,
	 * blend, frame width, frame x] or the older [type, x, y, bitmap, lift,
	 * blend] centred on x. Anything else is skipped. */
	Scratch &work = scratch();
	work.billboards.clear();
	work.billboardBitmaps.clear();
	work.billboardCentred.clear();
	const long count = arrayLength(surfaces);
	for (long i = 0; i < count && work.billboards.size() < FrameRenderer::kMaxBillboards; ++i)
	{
		const VALUE entry = rb_ary_entry(surfaces, i);
		const long length = arrayLength(entry);
		Billboard b;
		Bitmap *image = nullptr;
		bool centred = false;
		if (length >= 11)
		{
			image = bitmapArg(element(entry, 6));
			if (!image)
				continue;
			b.leftX = intAt(entry, 1, 0);
			b.leftRow = intAt(entry, 2, 0);
			b.rightX = intAt(entry, 3, 0);
			b.rightRow = intAt(entry, 4, 0);
			b.swapEnds = intAt(entry, 5, 0) != 0;
			b.lift = intAt(entry, 7, 0);
			b.blend = intAt(entry, 8, 0);
			b.frameWidth = intAt(entry, 9, 0);
			b.frameLeft = intAt(entry, 10, 0);
		}
		else if (length == 6)
		{
			image = bitmapArg(element(entry, 3));
			if (!image)
				continue;
			centred = true;
			b.leftX = intAt(entry, 1, 0);
			b.leftRow = intAt(entry, 2, 0);
			b.lift = intAt(entry, 4, 0);
			b.blend = intAt(entry, 5, 0);
		}
		else
		{
			continue;
		}
		work.billboards.push_back(b);
		work.billboardBitmaps.push_back(image);
		work.billboardCentred.push_back(centred ? 1 : 0);
	}

	Bitmap *target = bitmapArg(element(params, 0));
	frame.target = pixelsOf(target);
	frame.projection = tableView(tableArg(element(params, 1)));
	frame.rowData = pixelsOf(bitmapArg(element(params, 2)));
	frame.heights = tableView(tableArg(element(params, 3)));
	frame.atlas = pixelsOf(bitmapArg(element(params, 4)));
	frame.cells = tableView(tableArg(element(params, 5)));
	frame.wallAtlas = pixelsOf(bitmapArg(element(params, 6)));
	if (!frame.target.present() || !frame.projection.present() || !frame.rowData.present() ||
	    !frame.heights.present() || !frame.atlas.present() || !frame.cells.present() ||
	    !frame.wallAtlas.present())
		return INT2FIX(0);

	size_t kept = 0;
	for (size_t i = 0; i < work.billboards.size(); ++i)
	{
		const ImageView pixels = pixelsOf(work.billboardBitmaps[i]);
		if (!pixels.present())
			continue;
		const Billboard given = work.billboards[i];
		Billboard &b = work.billboards[kept++];
		if (work.billboardCentred[i])
		{
			b = centredBillboard(given.leftX, given.leftRow, pixels, given.lift, given.blend);
		}
		else
		{
			b = given;
			b.image = pixels;
		}
	}
	work.billboards.resize(kept);

	frame.billboards = work.billboards.empty() ? nullptr : work.billboards.data();
	frame.billboardCount = work.billboards.size();

	const int32_t lift = work.renderer.render(frame);
	publish(target);
	return INT2FIX(lift);
}
RB_METHOD_GUARD_END

void perspectiveBindingInit()
{
	/* The game script reopens `module HM7` later and adds its own helpers. */
	const VALUE gameModule = rb_define_module("HM7");
	const VALUE native = rb_define_module_under(gameModule, "Native");

	_rb_define_module_function(native, "apply_opacity", perspectiveApplyOpacity);
	_rb_define_module_function(native, "apply_zoom", perspectiveApplyZoom);
	_rb_define_module_function(native, "apply_lighting", perspectiveApplyLighting);
	_rb_define_module_function(native, "compute_m7", perspectiveComputeM7);
	_rb_define_module_function(native, "draw_heightmap", perspectiveDrawHeightmap);
	_rb_define_module_function(native, "draw_textureset", perspectiveDrawTextureset);
	_rb_define_module_function(native, "draw_map_tileset", perspectiveDrawMapTileset);
	_rb_define_module_function(native, "refresh_map_tileset", perspectiveRefreshMapTileset);
	_rb_define_module_function(native, "render_hm7", perspectiveRenderHM7);
	rb_define_const(native, "AVAILABLE", Qtrue);

	s_nativeModule = native;
	rb_gc_register_address(&s_nativeModule);
}
