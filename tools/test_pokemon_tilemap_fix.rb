#!/usr/bin/env ruby
# -*- coding: utf-8 -*-
# Behaviour tests for scripts/postload/pokemon_tilemap_fix.rb (cases
# TA1-TA16) on a fake engine.
#
# Run: ruby tools/test_pokemon_tilemap_fix.rb SCENARIO [BASE]
#   SCENARIO  main | no-tilemap | mkxp-off | empty-class | variant
#   BASE      stock (default when available) | synthetic
# "stock" is the real CustomTilemap of Pokemon Essentials ("Tilemap_XP"),
# read at run time from a suite game in $FGPLAY_TEST_GAMES or
# ~/FGplay-TestGames (nothing of it is stored in this repository);
# "synthetic" is a small stand-in written for this test with the same
# instance variables and helper methods. Scripts/ios-engine/
# test-compat-scripts.py runs every scenario with both bases on every Ruby.
# Bitmaps are lazy: a blit records where its pixels come from, so tilesets
# tens of thousands of pixels tall cost nothing. Ruby 1.8.7-compatible.

SCENARIO = ARGV[0] || 'main'
BASE_WANTED = ARGV[1]
TOOLS_DIR = File.dirname(File.expand_path(__FILE__))
PATCH = File.join(File.expand_path('..', TOOLS_DIR), 'scripts', 'postload', 'pokemon_tilemap_fix.rb')

$checks = 0
$failures = 0
$log = []

def check(label, actual, expected)
  $checks += 1
  return if actual == expected

  $failures += 1
  warn "FAIL [#{SCENARIO}] #{label}\n  expected: #{expected.inspect}\n  actual:   #{actual.inspect}"
end

def check_true(label, value)
  check(label, value ? true : false, true)
end

# ---------------------------------------------------------------- fake engine
# Pixels are integers: (colour << 8) | alpha; 0 is transparent.
$texture_limit = 16_384 # what makes a bitmap "mega" (engine maxTexSize)
$bitmaps_made = 0
$rects_made = 0

class Rect
  attr_accessor :x, :y, :width, :height

  def initialize(x = 0, y = 0, width = 0, height = 0)
    $rects_made += 1
    set(x, y, width, height)
  end

  def set(x, y, width, height)
    @x = x
    @y = y
    @width = width
    @height = height
    self
  end

  def to_a
    [@x, @y, @width, @height]
  end
end

class Color
  attr_reader :pixel

  def initialize(red = 0, green = 0, blue = 0, alpha = 255)
    @pixel = (((red.to_i & 255) << 24) | ((green.to_i & 255) << 16) | ((blue.to_i & 255) << 8) | (alpha.to_i & 255))
    @pixel = 0 if (@pixel & 255).zero?
  end

  def ==(other)
    other.is_a?(Color) && other.pixel == pixel
  end
end

class Tone
  def initialize(*args)
    @values = args
  end

  def ==(other)
    other.is_a?(Tone) && other.values == values
  end

  def values
    @values
  end
end

class Bitmap
  attr_reader :width, :height, :head

  def initialize(width, height)
    $bitmaps_made += 1
    @width = width.to_i
    @height = height.to_i
    @mega = @width > $texture_limit || @height > $texture_limit
    @head = nil
    @disposed = false
  end

  # A bitmap whose pixels come from `painter.call(x, y)` (a loaded file).
  def self.painted(width, height, painter)
    bitmap = new(width, height)
    bitmap.instance_variable_set(:@head, [:paint, painter, nil])
    bitmap
  end

  def self.max_size
    $config_max_size || $texture_limit
  end

  def mega?
    @mega
  end

  def dispose
    @disposed = true
  end

  def disposed?
    @disposed
  end

  def rect
    Rect.new(0, 0, @width, @height)
  end

  def blt(x, y, source, rect, _opacity = 255)
    raise 'disposed bitmap' if disposed? || source.disposed?

    @head = [:copy, x, y, rect.width, rect.height, rect.x, rect.y, rect.width, rect.height,
             source.head, source.width, source.height, @head]
  end

  def stretch_blt(dest, source, rect, _opacity = 255)
    raise 'disposed bitmap' if disposed? || source.disposed?

    @head = [:copy, dest.x, dest.y, dest.width, dest.height, rect.x, rect.y, rect.width, rect.height,
             source.head, source.width, source.height, @head]
  end

  def fill_rect(*args)
    x, y, width, height, color = args.length == 2 ? args[0].to_a + [args[1]] : args
    @head = [:fill, x, y, width, height, color.pixel, @head]
  end

  def clear
    @head = nil
  end

  def pixel(x, y)
    return 0 if x < 0 || y < 0 || x >= @width || y >= @height

    Bitmap.resolve(@head, x, y)
  end

  def self.resolve(node, x, y)
    while node
      case node[0]
      when :paint
        return node[1].call(x, y)
      when :fill
        return node[5] if x >= node[1] && y >= node[2] && x < node[1] + node[3] && y < node[2] + node[4]
      when :copy
        dx = x - node[1]
        dy = y - node[2]
        if dx >= 0 && dy >= 0 && dx < node[3] && dy < node[4]
          sx = node[5] + dx * node[7] / node[3]
          sy = node[6] + dy * node[8] / node[4]
          if sx >= 0 && sy >= 0 && sx < node[10] && sy < node[11]
            value = resolve(node[9], sx, sy)
            return value unless value.zero?
          end
        end
      end
      node = node.last
    end
    0
  end
end

class Viewport
  attr_accessor :ox, :oy
  attr_reader :rect

  def initialize(x = 0, y = 0, width = 640, height = 480)
    @rect = Rect.new(x, y, width, height)
    @ox = 0
    @oy = 0
  end

  def dispose; end
end

class Sprite
  attr_accessor :x, :y, :z, :ox, :oy, :visible, :tone, :color, :opacity, :blend_type
  attr_reader :bitmap, :src_rect, :viewport

  def initialize(viewport = nil)
    @viewport = viewport
    @src_rect = Rect.new(0, 0, 0, 0)
    @disposed = false
    @x = @y = @z = @ox = @oy = 0
  end

  # Like the engine: assigning a new bitmap resets src_rect to its size.
  def bitmap=(value)
    return if value.equal?(@bitmap)

    @bitmap = value
    @src_rect.set(0, 0, value.width, value.height) if value
  end

  def dispose
    @disposed = true
  end

  def disposed?
    @disposed
  end
end

class Tilemap
  def initialize(_viewport = nil); end
end

class Table
  attr_reader :xsize, :ysize, :zsize

  def initialize(xsize, ysize = 1, zsize = 1)
    @xsize = xsize
    @ysize = ysize
    @zsize = zsize
    @data = Array.new(xsize * ysize * zsize, 0)
  end

  def [](x, y = 0, z = 0)
    return nil if x < 0 || y < 0 || z < 0 || x >= @xsize || y >= @ysize || z >= @zsize

    @data[x + y * @xsize + z * @xsize * @ysize]
  end

  def []=(*args)
    value = args.pop
    x, y, z = args
    @data[x + (y || 0) * @xsize + (z || 0) * @xsize * @ysize] = value
  end
end

module Graphics
  @frame_count = 0
  @resets = 0

  class << self
    attr_accessor :frame_count, :resets
  end

  def self.width
    640
  end

  def self.height
    480
  end

  def self.frame_reset
    @resets += 1
  end
end

module System
  def self.puts(*args)
    $log.concat(args.map { |arg| arg.to_s })
  end
end

# ---------------------------------------------------------------- tilemap base
def stock_source
  begin
    require 'zlib'
  rescue LoadError
    return nil
  end
  roots = [ENV['FGPLAY_TEST_GAMES'], File.join(ENV['HOME'].to_s, 'FGplay-TestGames')].compact
  ['Pokemon Africanvs', 'Aventura Generica A', 'Realidea V4.1', 'Pokemon Z V2.18'].each do |game|
    roots.each do |root|
      path = File.join(root, game, 'Data', 'Scripts.rxdata')
      next unless File.file?(path)

      Marshal.load(File.open(path, 'rb') { |io| io.read }).each do |entry|
        next unless entry[1] == 'Tilemap_XP'

        source = Zlib::Inflate.inflate(entry[2])
        source.force_encoding('UTF-8') if source.respond_to?(:force_encoding)
        return [game, source]
      end
    end
  end
  nil
end

# Minimal stand-in with the instance variables and helpers the patch uses.
# The four patched methods are the plain, unfolded versions.
SYNTHETIC_BASE = <<'RUBY'
class CustomTilemapSprite < Sprite; end

class CustomTilemap
  Animated_Autotiles_Frames = 15
  attr_reader :tileset, :autotiles, :map_data, :priorities, :viewport
  attr_accessor :ox, :oy, :visible

  def initialize(viewport)
    @viewport = viewport
    @autotiles = []
    @visible = true
    @ox = 0
    @oy = 0
    @tileWidth = (Game_Map::TILEWIDTH rescue 32)
    @tileHeight = (Game_Map::TILEHEIGHT rescue 32)
    @tileSrcWidth = 32
    @tileSrcHeight = 32
    @diffsizes = @tileWidth != 32 || @tileHeight != 32
    @layer0 = CustomTilemapSprite.new(viewport)
    @layer0.bitmap = Bitmap.new(Graphics.width + 320, Graphics.height + 320)
    @oxLayer0 = 0
    @oyLayer0 = 0
    @layer0clip = true
    @firsttime = true
    @usedsprites = false
    @autotileInfo = []
    @regularTileInfo = []
    @autosprites = []
    @framecount = [0, 0, 0, 0, 0, 0, 0, 0]
    @prioautotiles = []
    @fullyrefreshedautos = false
    @tilesetChanged = true
  end

  def tileset=(value)
    @tileset = value
    @tilesetChanged = true
  end

  def map_data=(value)
    @map_data = value
    @tilesetChanged = true
  end

  def priorities=(value)
    @priorities = value
    @tilesetChanged = true
  end

  def shown?
    @visible && @map_data && @map_data.xsize > 1 && @map_data.ysize > 1
  end

  # Autotiles here are one tile tall: frame n is the n-th 32 px cell.
  def bltAutotile(bitmap, x, y, id, frame)
    return if frame < 0
    autotile = @autotiles[id / 48 - 1]
    return if !autotile || autotile.disposed?
    source = Rect.new(frame * @tileSrcWidth, 0, @tileSrcWidth, @tileSrcHeight)
    if @diffsizes
      bitmap.stretch_blt(Rect.new(x, y, @tileWidth, @tileHeight), autotile, source)
    else
      bitmap.blt(x, y, autotile, source)
    end
  end

  def autotileNumFrames(id)
    autotile = @autotiles[id / 48 - 1]
    autotile && !autotile.disposed? ? autotile.width / @tileSrcWidth : 0
  end

  def autotileFrame(id)
    frames = autotileNumFrames(id)
    return -1 if frames == 0
    (Graphics.frame_count / Animated_Autotiles_Frames) % frames
  end

  def repaintAutotiles
    @autotileInfo.each_with_index do |tile, id|
      next unless tile
      tile.clear
      bltAutotile(tile, 0, 0, id, autotileFrame(id))
    end
  end

  def getAutotile(sprite, id)
    tile = @autotileInfo[id]
    unless tile
      tile = Bitmap.new(@tileWidth, @tileHeight)
      bltAutotile(tile, 0, 0, id, autotileFrame(id))
      @autotileInfo[id] = tile
    end
    sprite.bitmap = tile
  end

  def getRegularTile(sprite, id)
    sprite.bitmap = @tileset
    sprite.src_rect.set(((id - 384) & 7) * 32, ((id - 384) >> 3) * 32, 32, 32)
  end

  def addTile(tiles, count, xpos, ypos, id)
    sprite = tiles[count] || CustomTilemapSprite.new(@viewport)
    tiles[count] = sprite
    tiles[count + 1] = id >= 384 ? 0 : 1
    sprite.x = xpos
    sprite.y = ypos
    id >= 384 ? getRegularTile(sprite, id) : getAutotile(sprite, id)
    count + 2
  end

  def refresh_autotiles
    @autotileInfo.clear
    @prioautotiles = []
    @priorect = nil
    @priorectautos = nil
    7.times { |i| @framecount[i] = autotileNumFrames(48 * (i + 1)) }
    if @map_data.xsize > 100 || @map_data.ysize > 100
      @fullyrefreshedautos = false
      return
    end
    @map_data.ysize.times do |y|
      @map_data.xsize.times do |x|
        animated = (0...@map_data.zsize).any? do |z|
          id = @map_data[x, y, z]
          id >= 48 && id < 384 && @priorities[id] == 0 && @framecount[id / 48 - 1] >= 2
        end
        @prioautotiles.push([x, y]) if animated
      end
    end
    @fullyrefreshedautos = true
  end

  def refreshLayer0(autotiles = false)
    true
  end
end
RUBY

def load_patch
  source = File.open(PATCH, 'rb') { |io| io.read }
  source.force_encoding('UTF-8') if source.respond_to?(:force_encoding)
  eval(source, nil, PATCH, 1)
end

def load_base
  stock = BASE_WANTED == 'synthetic' ? nil : stock_source
  if BASE_WANTED == 'stock' && stock.nil?
    puts 'SKIP stock CustomTilemap not found (set FGPLAY_TEST_GAMES)'
    exit 0
  end
  if stock
    eval(stock[1], nil, 'Tilemap_XP', 1)
    "stock #{stock[0]}"
  else
    eval(SYNTHETIC_BASE, nil, 'synthetic_tilemap', 1)
    'synthetic'
  end
end

# ---------------------------------------------------------------- helpers
TILE = 32

# Every 32x32 tile of a tileset has its own colour: its index + 1. One tile,
# HALF_TILE, is opaque on its left half only.
HALF_TILE = 7
def tile_pixel(x, y)
  index = (y / TILE) * 8 + (x / TILE)
  return 0 if index == HALF_TILE && (x % TILE) >= 16

  ((index + 1) << 8) | 255
end

def tileset(width, height)
  Bitmap.painted(width, height, lambda { |x, y| tile_pixel(x, y) })
end

def autotile_pixel(frame)
  ((0x400000 + frame) << 8) | 255
end

def autotile_strip(frames)
  Bitmap.painted(frames * TILE, TILE, lambda { |x, _y| autotile_pixel(x / TILE) })
end

def regular_id(row, column)
  384 + row * 8 + column
end

def use_limit(limit)
  $MKXP_MAX_TEX_SIZE = limit
  $texture_limit = limit
end

def new_tilemap
  CustomTilemap.new(Viewport.new(0, 0, 640, 480))
end

def tile_rect_of(tilemap, id)
  sprite = CustomTilemapSprite.new(tilemap.viewport)
  tilemap.send(:getRegularTile, sprite, id)
  [sprite.bitmap, sprite.src_rect.to_a]
end

# True when the 32x32 block at (x, y) of `bitmap` shows tile `index`.
def shows_tile?(bitmap, x, y, index)
  expected = ((index + 1) << 8) | 255
  [[0, 0], [31, 0], [0, 31], [31, 31], [15, 16]].all? { |dx, dy| bitmap.pixel(x + dx, y + dy) == expected }
end

def layer0_of(tilemap)
  tilemap.instance_variable_get(:@layer0).bitmap
end

def ivar(object, name)
  object.instance_variable_get(name)
end

# Map with every tile of priority 0 (Table defaults) and the given cells.
def build_map(tilemap, width, height, cells, autotile_frames = 4)
  map = Table.new(width, height, 3)
  cells.each { |x, y, z, id| map[x, y, z] = id }
  tilemap.autotiles[0] = autotile_strip(autotile_frames)
  tilemap.map_data = map
  tilemap.priorities = Table.new(384 + 8 * 2000)
  tilemap.send(:refresh_autotiles)
  map
end

$MKXP = true
use_limit(16_384)

# ---------------------------------------------------------------- scenarios
case SCENARIO
when 'no-tilemap'
  # TA14: games without CustomTilemap (Essentials v19+, folder loaders).
  load_patch
  check('CustomTilemap still undefined', defined?(CustomTilemap), nil)
  check('no log line', $log, [])
  check('freeze switch defined and off', $fgplay_freeze_animated_autotiles, false)

when 'mkxp-off'
  # RA1: without $MKXP nothing is touched, even with CustomTilemap present.
  $MKXP = false
  base = load_base
  before = %w[tileset= getRegularTile refreshLayer0 repaintAutotiles].map { |name| CustomTilemap.instance_method(name) }
  load_patch
  after = %w[tileset= getRegularTile refreshLayer0 repaintAutotiles].map { |name| CustomTilemap.instance_method(name) }
  check("methods untouched (#{base})", after, before)
  check('no log line', $log, [])
  check_true('no helper added', !CustomTilemap.private_method_defined?(:fgplay_tile_source))

when 'empty-class'
  # TA16 / RA2: a CustomTilemap without the Essentials methods.
  eval('class CustomTilemap; end', nil, 'empty', 1)
  error = begin
    load_patch
    nil
  rescue Exception => e # rubocop:disable Lint/RescueException
    e
  end
  check('no exception', error, nil)
  check('nothing defined', CustomTilemap.instance_methods(false) + CustomTilemap.private_instance_methods(false), [])
  check('one log line explaining why', $log.length, 1)
  check_true('the log line names a missing method', $log[0].to_s.include?('refreshLayer0'))

when 'variant'
  # TA15 / RA13: a refreshLayer0 with two optional arguments (Realidea's
  # KleinAnimatedTiles) keeps its own method and no tileset is folded.
  unless UnboundMethod.method_defined?(:parameters)
    puts "SKIP variant: Ruby #{RUBY_VERSION} cannot tell one optional argument from two (Realidea runs on 3.1)"
    exit 0
  end
  base = load_base
  eval(<<'RUBY', nil, 'variant', 1)
class CustomTilemap
  def refreshLayer0(autotiles = false, only_animated = false)
    [:variant, autotiles, only_animated]
  end

  alias variant_repaint repaintAutotiles
  def repaintAutotiles
    variant_repaint
    @variant_repainted = true
  end
end
RUBY
  variant_method = CustomTilemap.instance_method(:refreshLayer0)
  load_patch
  check("refreshLayer0 kept (#{base})", CustomTilemap.instance_method(:refreshLayer0), variant_method)
  check('arity unchanged', CustomTilemap.instance_method(:refreshLayer0).arity, variant_method.arity)
  check_true('the log explains the kept method', $log.any? { |line| line.include?('refreshLayer0') && line.include?('kept') })
  tilemap = new_tilemap
  check('two-argument call still works', tilemap.refreshLayer0(false, true), [:variant, false, true])
  mega = tileset(256, 25_000)
  tilemap.tileset = mega
  check_true('a mega tileset is not folded', tilemap.tileset.equal?(mega) && !mega.disposed?)
  build_map(tilemap, 10, 10, [])
  tilemap.repaintAutotiles
  check("the game's repaintAutotiles still runs inside the wrapper", ivar(tilemap, :@variant_repainted), true)

when 'main'
  base = load_base
  $VERBOSE = true
  warnings = ''
  recorder = Object.new
  recorder.instance_variable_set(:@text, warnings)
  def recorder.write(*parts)
    parts.each { |part| @text << part.to_s }
    parts.length
  end
  real_stderr = $stderr
  $stderr = recorder
  begin
    load_patch
  ensure
    $stderr = real_stderr
    $VERBOSE = false
  end
  check('no Ruby warnings (RA24)', warnings, '')
  check('one install log line', $log.length, 1)
  check_true('the log line gives the tallest tileset (16384 / 256 * 16384)', $log[0].to_s.include?('1048576'))
  check_true('freeze switch defined and off', $fgplay_freeze_animated_autotiles == false)
  check('signatures stay Essentials-like', [CustomTilemap.instance_method(:getRegularTile).arity,
                                            CustomTilemap.instance_method(:refreshLayer0).arity], [2, -1])

  # TA1
  original = tileset(256, 25_000)
  tilemap = new_tilemap
  tilemap.instance_variable_set(:@tilesetChanged, false)
  tilemap.tileset = original
  folded = tilemap.tileset
  check('TA1 folded size', [folded.width, folded.height], [512, 16_384])
  check('TA1 folded bitmap is not mega', folded.mega?, false)
  check('TA1 original disposed (RA6)', original.disposed?, true)
  check('RA14 tileset change flagged', ivar(tilemap, :@tilesetChanged), true)
  bitmap, rect = tile_rect_of(tilemap, regular_id(600, 5))
  check('TA1 tile 5189 source rect', rect, [416, 2816, 32, 32])
  check_true('TA1 sprite reads the folded tileset', bitmap.equal?(folded))
  check_true('TA1 tile colour preserved', shows_tile?(folded, 416, 2816, 600 * 8 + 5))

  # TA2
  check('TA2 last row of column 0', tile_rect_of(tilemap, regular_id(511, 0))[1], [0, 16_352, 32, 32])
  check('TA2 first row of column 1', tile_rect_of(tilemap, regular_id(512, 0))[1], [256, 0, 32, 32])
  check_true('TA2 colours', shows_tile?(folded, 0, 16_352, 511 * 8) && shows_tile?(folded, 256, 0, 512 * 8))

  # RA4: every source pixel lands at its folded place (sampled rows).
  sample_ok = [0, 31, 16_383, 16_384, 16_385, 24_999].all? do |row|
    column = row / 16_384
    [0, 37, 255].all? { |x| folded.pixel(256 * column + x, row - column * 16_384) == tile_pixel(x, row) }
  end
  check_true('RA4 sampled pixels', sample_ok)

  # TA3
  tall = tileset(256, 40_026)
  three = new_tilemap
  three.tileset = tall
  check('TA3 folded size', [three.tileset.width, three.tileset.height], [768, 16_384])
  check('TA3 last source row', three.tileset.pixel(512 + 3, 40_025 - 32_768), tile_pixel(3, 40_025))
  check('TA3 rows 32768..40025 in column 2', three.tileset.pixel(512 + 200, 7257), tile_pixel(200, 40_025))
  check('TA3 nothing past the last row', three.tileset.pixel(512, 7258), 0)
  check('TA3 tile row at y=39968', tile_rect_of(three, regular_id(39_968 / 32, 2))[1], [576, 7200, 32, 32])

  # TA4: exact multiple, the last column is copied in full.
  exact = tileset(256, 32_768)
  four = new_tilemap
  four.tileset = exact
  check('TA4 folded size', [four.tileset.width, four.tileset.height], [512, 16_384])
  check('TA4 second column filled', four.tileset.pixel(256 + 5, 16_383), tile_pixel(5, 32_767))
  check('TA4 second column top', four.tileset.pixel(256 + 5, 0), tile_pixel(5, 16_384))

  # TA5
  normal = tileset(256, 16_064)
  five = new_tilemap
  five.tileset = normal
  check_true('TA5 same object, not disposed', five.tileset.equal?(normal) && !normal.disposed?)
  check('TA5 untranslated read', tile_rect_of(five, regular_id(16_000 / 32, 1))[1], [32, 16_000, 32, 32])
  use_limit(16_380)
  odd = tileset(256, 16_370)
  five_b = new_tilemap
  five_b.tileset = odd
  check_true('TA5 L=16380: tileset kept', five_b.tileset.equal?(odd))
  check('TA5 L=16380: row 16352 untranslated (RA8)', tile_rect_of(five_b, regular_id(16_352 / 32, 0))[1],
        [0, 16_352, 32, 32])
  use_limit(16_384)

  # TA6
  wide = tileset(512, 20_000)
  six = new_tilemap
  six.tileset = wide
  check_true('TA6 width 512 kept as is', six.tileset.equal?(wide) && !wide.disposed?)

  # TA7
  use_limit(1024)
  too_tall = tileset(256, 4097)
  seven = new_tilemap
  made_before = $bitmaps_made
  error = begin
    seven.tileset = too_tall
    nil
  rescue RuntimeError => e
    e
  end
  check('TA7 RuntimeError', error.class, RuntimeError)
  message = error ? error.message : ''
  check_true("TA7 message names 4097, 1024 and 4096 (#{message})",
             message.include?('4097') && message.include?('1024') && message.include?('4096'))
  check('TA7 no bitmap left behind (RA5)', $bitmaps_made, made_before)
  check('TA7 original untouched', too_tall.disposed?, false)
  fits = tileset(256, 4096)
  seven.tileset = fits
  check('TA7 4096 folds into 1024x1024', [seven.tileset.width, seven.tileset.height], [1024, 1024])
  use_limit(16_384)

  # RA9: the real limit, not an inflated Bitmap.max_size, sizes the fold;
  # without $MKXP_MAX_TEX_SIZE, Bitmap.max_size is the fallback.
  $config_max_size = 32_768
  inflated = new_tilemap
  inflated.tileset = tileset(256, 25_000)
  check('RA9 fold uses the hardware limit', [inflated.tileset.width, inflated.tileset.height], [512, 16_384])
  $config_max_size = nil
  saved_limit = $MKXP_MAX_TEX_SIZE
  $MKXP_MAX_TEX_SIZE = nil
  fallback = new_tilemap
  fallback.tileset = tileset(256, 25_000)
  check('RA9 Bitmap.max_size fallback', [fallback.tileset.width, fallback.tileset.height], [512, 16_384])
  $MKXP_MAX_TEX_SIZE = saved_limit
  # A fold that would still be mega (engine configured below the hardware).
  $texture_limit = 8192
  still_mega = tileset(256, 9000)
  nine = new_tilemap
  $log = []
  nine.tileset = still_mega
  check_true('RA9 still-mega fold keeps the original', nine.tileset.equal?(still_mega) && !still_mega.disposed?)
  check('RA9 logs one line', $log.length, 1)
  check('RA9 untranslated reads afterwards', tile_rect_of(nine, regular_id(260, 0))[1], [0, 8320, 32, 32])
  use_limit(16_384)

  # TA8: TilemapLoader#setClass hands the folded bitmap to a new tilemap.
  eight = new_tilemap
  eight.tileset = folded
  check_true('TA8 same object kept', eight.tileset.equal?(folded) && !folded.disposed?)
  check('TA8 tile 4480', tile_rect_of(eight, regular_id(512, 0))[1], [256, 0, 32, 32])
  # RA7 by geometry only (no marker): 512 x H.
  geometric = tileset(512, 16_384)
  eight_b = new_tilemap
  eight_b.tileset = geometric
  check('RA7 folded geometry is read folded', tile_rect_of(eight_b, regular_id(512, 0))[1], [256, 0, 32, 32])

  # RA10 / RA23: reads allocate nothing; a reused sprite gets a fresh rect.
  sprite = CustomTilemapSprite.new(tilemap.viewport)
  tilemap.send(:getRegularTile, sprite, regular_id(3, 3))
  rects = $rects_made
  bitmaps = $bitmaps_made
  100.times { |n| tilemap.send(:getRegularTile, sprite, regular_id(n * 7, n % 8)) }
  check('RA23 getRegularTile allocates nothing', [$rects_made - rects, $bitmaps_made - bitmaps], [0, 0])
  sprite.x = 7
  sprite.z = 9
  tilemap.send(:getRegularTile, sprite, regular_id(600, 5))
  check('RA10 sprite position and z untouched', [sprite.x, sprite.z], [7, 9])
  check('RA10 reused sprite rect', sprite.src_rect.to_a, [416, 2816, 32, 32])
  sprite.bitmap = autotile_strip(4)
  check('RA10 switching to an autotile leaves no stale rect', sprite.src_rect.to_a, [0, 0, 128, 32])

  # Full layer-0 pass on a folded tileset (RA21, RA22, RA17).
  painter = new_tilemap
  painter.tileset = tileset(256, 25_000)
  build_map(painter, 40, 30, [[3, 2, 0, regular_id(700, 6)], [4, 2, 1, regular_id(10, 1)]])
  resets = Graphics.resets
  check('RA17 full pass answers true', painter.refreshLayer0, true)
  check('RA22 frame_reset after the full pass', Graphics.resets - resets, 1)
  canvas = layer0_of(painter)
  ox0 = ivar(painter, :@oxLayer0)
  oy0 = ivar(painter, :@oyLayer0)
  check('RA22 quarter margins', [ox0, oy0], [-(960 >> 2), -(800 >> 2)])
  check_true('RA21 folded tile drawn in place', shows_tile?(canvas, 3 * 32 - ox0, 2 * 32 - oy0, 700 * 8 + 6))
  check_true('RA21 upper layer drawn in place', shows_tile?(canvas, 4 * 32 - ox0, 2 * 32 - oy0, 10 * 8 + 1))
  rects = $rects_made
  bitmaps = $bitmaps_made
  check('RA17 cached window answers true', painter.refreshLayer0, true)
  check('RA23 cached window allocates nothing', [$rects_made - rects, $bitmaps_made - bitmaps], [0, 0])
  check('RA17 cached window src_rect', ivar(painter, :@layer0).src_rect.to_a, [240, 200, 640, 480])
  painter.instance_variable_set(:@usedsprites, true)
  painter.instance_variable_set(:@firsttime, true)
  check('RA17 sprites in use: false', painter.refreshLayer0, false)
  painter.instance_variable_set(:@usedsprites, false)

  # TA9 / RA15 / RA16: the freeze switch.
  frozen = new_tilemap
  frozen.tileset = tileset(256, 1024)
  build_map(frozen, 20, 15, [[2, 2, 0, 48]])
  Graphics.frame_count = 0
  frozen.refreshLayer0
  frozen.refreshLayer0(true)
  cached = ivar(frozen, :@autotileInfo)[48]
  check_true('TA9 animated autotile cached', cached)
  check('TA9 cache at frame 0', cached && cached.pixel(5, 5), autotile_pixel(0))
  blits = 0
  frozen_singleton = class << frozen; self; end
  frozen_singleton.send(:define_method, :bltAutotile) do |*args|
    blits += 1
    super(*args)
  end
  canvas = layer0_of(frozen)
  head = canvas.head
  $fgplay_freeze_animated_autotiles = true
  Graphics.frame_count = 15
  frozen.repaintAutotiles
  check('TA9 frozen: refreshLayer0(true) answers true', frozen.refreshLayer0(true), true)
  check('TA9 frozen: cache keeps frame 0', cached.pixel(5, 5), autotile_pixel(0))
  check('TA9 frozen: no bltAutotile call', blits, 0)
  check_true('RA16 frozen: layer 0 untouched', canvas.head.equal?(head))
  $fgplay_freeze_animated_autotiles = false
  frozen.repaintAutotiles
  check('TA9 running: cache moves to frame 1', cached.pixel(5, 5), autotile_pixel(1))
  frozen.refreshLayer0(true)
  check('TA9 running: layer 0 shows frame 1', canvas.pixel(2 * 32 - ivar(frozen, :@oxLayer0) + 5,
                                                          2 * 32 - ivar(frozen, :@oyLayer0) + 5), autotile_pixel(1))
  hidden = new_tilemap
  hidden.tileset = tileset(256, 1024)
  build_map(hidden, 20, 15, [[2, 2, 0, 48]])
  hidden.visible = false
  head = layer0_of(hidden).head
  check('RA16 not shown: true without drawing', [hidden.refreshLayer0(true), layer0_of(hidden).head.equal?(head)],
        [true, true])

  # TA10 / RA18: listed animated cells as [x, y] or as hash keys.
  [false, true].each do |as_hash|
    listed = new_tilemap
    listed.tileset = tileset(256, 1024)
    build_map(listed, 60, 40, [])
    cells = [[5, 5], [31, 3], [32, 3], [12, 26], [12, 27]]
    listed.instance_variable_set(:@prioautotiles, as_hash ? Hash[cells.map { |cell| [cell, true] }] : cells)
    listed.instance_variable_set(:@fullyrefreshedautos, true)
    listed.instance_variable_set(:@oxLayer0, 0)
    listed.instance_variable_set(:@oyLayer0, 0)
    listed.instance_variable_set(:@priorect, nil)
    listed.instance_variable_set(:@priorectautos, nil)
    outcome = begin
      listed.refreshLayer0(true)
    rescue NoMethodError => e
      e
    end
    form = as_hash ? 'hash' : 'array'
    check("TA10 #{form}: no exception", outcome, true)
    kept = (ivar(listed, :@priorectautos) || []).map { |cell| [cell[0], cell[1]] }.sort
    check("TA10 #{form}: cells inside the area, bounds included", kept, [[5, 5], [12, 26], [31, 3]])
  end
  three_d = new_tilemap
  three_d.tileset = tileset(256, 1024)
  build_map(three_d, 60, 40, [])
  three_d.instance_variable_set(:@prioautotiles, [[5, 5, 0], [40, 5, 1]])
  three_d.instance_variable_set(:@fullyrefreshedautos, true)
  three_d.refreshLayer0(true)
  check('RA18 [x, y, z] entries', ivar(three_d, :@priorectautos).map { |cell| cell[0, 2] }, [[5, 5]])

  # RA20: more than 500 repainted cells reset the frame timer.
  many = new_tilemap
  many.tileset = tileset(256, 1024)
  build_map(many, 60, 40, [])
  many.instance_variable_set(:@prioautotiles, (0...600).map { |n| [n % 30, n / 30] })
  many.instance_variable_set(:@fullyrefreshedautos, true)
  resets = Graphics.resets
  many.refreshLayer0(true)
  check('RA20 frame_reset after 600 cells', Graphics.resets - resets, 1)

  # TA11 / RA19: big map, animated water under a half-transparent tile.
  big = new_tilemap
  big.tileset = tileset(256, 25_000)
  build_map(big, 120, 30, [[10, 10, 0, 48], [10, 10, 1, regular_id(0, HALF_TILE)], [11, 10, 0, regular_id(700, 2)]])
  check('TA11 map is past the listing size', ivar(big, :@fullyrefreshedautos), false)
  Graphics.frame_count = 0
  big.refreshLayer0
  Graphics.frame_count = 15
  check('TA11 autotile pass answers true', big.refreshLayer0(true), true)
  canvas = layer0_of(big)
  cell_x = 10 * 32 - ivar(big, :@oxLayer0)
  cell_y = 10 * 32 - ivar(big, :@oyLayer0)
  check('TA11 regular tile kept over the water', canvas.pixel(cell_x + 4, cell_y + 4), tile_pixel(HALF_TILE * 32 + 4, 4))
  check('TA11 water shows frame 1, opaque', canvas.pixel(cell_x + 20, cell_y + 4), autotile_pixel(1))
  check_true('TA11 neighbour cell (folded tile) intact',
             shows_tile?(canvas, 11 * 32 - ivar(big, :@oxLayer0), cell_y, 700 * 8 + 2))

  # TA12 / RA11: 48 px screen tiles stretch 32 px sources.
  eval('class Game_Map; TILEWIDTH = 48; TILEHEIGHT = 48; end', nil, 'game_map', 1)
  scaled = new_tilemap
  scaled.tileset = tileset(256, 25_000)
  build_map(scaled, 30, 20, [[0, 0, 0, 384], [1, 0, 0, regular_id(600, 5)]])
  scaled.refreshLayer0
  canvas = layer0_of(scaled)
  base_x = -ivar(scaled, :@oxLayer0)
  base_y = -ivar(scaled, :@oyLayer0)
  first_tile = (1 << 8) | 255
  check('TA12 refreshLayer0: stretched to 48 px',
        [canvas.pixel(base_x + 24, base_y + 24), canvas.pixel(base_x + 47, base_y + 47), canvas.pixel(base_x + 48, base_y + 1)],
        [first_tile, first_tile, ((600 * 8 + 5 + 1) << 8) | 255])
  tile_sprite = CustomTilemapSprite.new(scaled.viewport)
  scaled.send(:getRegularTile, tile_sprite, 384)
  check('TA12 getRegularTile: 48x48 tile bitmap', [tile_sprite.bitmap.width, tile_sprite.bitmap.height], [48, 48])
  check('TA12 getRegularTile: centre and far corner',
        [tile_sprite.bitmap.pixel(24, 24), tile_sprite.bitmap.pixel(47, 47)], [first_tile, first_tile])
  check_true('RA12 tile bitmap kept in the game cache', ivar(scaled, :@regularTileInfo)[384].equal?(tile_sprite.bitmap))
  scaled.send(:getRegularTile, tile_sprite, regular_id(600, 5))
  check('TA12 folded source stretched', tile_sprite.bitmap.pixel(30, 30), ((600 * 8 + 5 + 1) << 8) | 255)
  Object.send(:remove_const, :Game_Map)

  # A second evaluation changes nothing.
  methods_before = %w[tileset= getRegularTile refreshLayer0 repaintAutotiles].map { |name| CustomTilemap.instance_method(name) }
  $log = []
  load_patch
  check('second evaluation keeps the methods',
        %w[tileset= getRegularTile refreshLayer0 repaintAutotiles].map { |name| CustomTilemap.instance_method(name) },
        methods_before)
  check('second evaluation is silent', $log, [])
  puts "BASE #{base}"
else
  warn "unknown scenario #{SCENARIO}"
  exit 2
end

if $failures.zero?
  puts "PASS #{$checks} checks (#{SCENARIO}, #{BASE_WANTED || 'auto'} base, Ruby #{RUBY_VERSION})"
else
  warn "#{$failures} of #{$checks} checks FAILED (#{SCENARIO}, Ruby #{RUBY_VERSION})"
  exit 1
end
