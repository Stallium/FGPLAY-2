#!/usr/bin/env ruby
# Tests scripts/postload/pokemon_native_tilemap.rb: which scripts get the
# native map, and that the choice and the autotiles behave. Runs on every Ruby
# the engine ships (1.8, 1.9, 3.1) and on the host.
#
# Usage: test_pokemon_native_tilemap.rb

ROOT = File.expand_path('..', File.dirname(File.expand_path(__FILE__)))
POSTLOAD = File.join(ROOT, 'scripts', 'postload', 'pokemon_native_tilemap.rb')
BOOTSTRAP = File.join(ROOT, 'binding', 'script-bootstrap.cpp')
CODE = File.open(POSTLOAD, 'rb') { |f| f.read }
KNOWN = CODE[/checksum == (0x[0-9a-f]{8})/, 1]

$failures = 0
def check(ok, label)
  return if ok

  $failures += 1
  puts "FAIL: #{label}"
end

module Graphics
  class << self
    attr_accessor :frame_count
  end
end

$warnings = []
module Kernel
  def warn(text)
    $warnings << text.to_s
  end
end

# A stand-in with the shape of Essentials' scripts.
LOADER = <<'RUBY'
class TilemapLoader
  attr_reader :tilemap, :built
  def initialize(viewport)
    @built = 0
    updateClass
  end

  def updateClass
    setClass($perspective ? Draw_Tilemap : CustomTilemap)
  end

  def setClass(cls)
    @built += 1
    @tilemap = cls.new(nil)
  end
end
RUBY

MAPS = <<'RUBY'
class CustomTilemap
  def initialize(viewport); end
  def disposed?; false; end
end



class SynchronizedTilemapAutotilesInternal
  # A comment that forks reword.
  def sync
    :original
  end
end



class SynchronizedTilemap < Tilemap
  def update
    super
  end
end



class Draw_Tilemap < CustomTilemap
end
RUBY

CLASSES = [:TilemapLoader, :CustomTilemap, :SynchronizedTilemapAutotilesInternal,
           :SynchronizedTilemap, :Draw_Tilemap, :Tilemap, :FGPLAY_NATIVE_TILEMAP]

# Loads the scripts as a game would, then the postload.
def play(scripts, code, base = 'def initialize(v); @gone = false; end; def disposed?; @gone; end; ' \
                               'def dispose; @gone = true; end; def update; end')
  CLASSES.each { |name| Object.send(:remove_const, name) if Object.const_defined?(name) }
  $perspective = false
  $warnings.clear
  Object.class_eval("class Tilemap; #{base}; end")
  scripts.each { |source| Object.class_eval(source) }
  $RGSS_SCRIPTS = scripts.map { |source| [1, 'Script', '', source] }
  Object.class_eval(code)
  Object.const_defined?(:FGPLAY_NATIVE_TILEMAP)
end

check(!play([LOADER, MAPS], CODE), 'installed on scripts it was never checked against')
check(TilemapLoader.new(nil).tilemap.instance_of?(CustomTilemap), 'unknown scripts lost their own map')
checksum = $warnings.join[/checksum=([0-9a-f]{8})/, 1]
check(!checksum.nil?, "no diagnostic about unknown scripts: #{$warnings.inspect}")

# From here the stand-in is the checked source.
known = CODE.sub(KNOWN, "0x#{checksum}")
check(play([LOADER, MAPS], known), 'not installed on the checked scripts')
loader = TilemapLoader.new(nil)
check(loader.tilemap.instance_of?(SynchronizedTilemap), 'the native map is not used')

# Options screens choose again with the map open.
first = loader.tilemap
loader.updateClass
check(loader.tilemap.equal?(first) && loader.built == 1, 'the open native map was replaced')
first.dispose
loader.updateClass
check(loader.built == 2, 'a disposed map was kept')

$perspective = true
loader.updateClass
check(loader.tilemap.instance_of?(Draw_Tilemap), 'the perspective map was replaced')
$perspective = false
loader.updateClass
check(loader.tilemap.instance_of?(SynchronizedTilemap), 'no way back from the perspective map')

# The same scripts with other line endings, spacing and comments.
variant = MAPS.gsub("\n", "\r\n").gsub('# A comment that forks reword.', '# Otro comentario')
check(play([LOADER, variant], known), 'line endings or comments changed the decision')

# Any other script that touches the same classes.
check(!play([LOADER, MAPS, "class TilemapLoader\n def tone; end\nend\n"], known), 'a reopened loader was accepted')
check(!play([LOADER, MAPS, "class SynchronizedTilemap\n def tone; end\nend\n"], known), 'a reopened map was accepted')
check(!play([LOADER, MAPS.sub('super', 'nil')], known), 'an edited map was accepted')
check(!play([LOADER.sub('class TilemapLoader', 'class TilemapLoader2')], known), 'installed without a loader')

# Essentials v17: the loader also hands over the terrain tags, which
# CustomTilemap uses to draw reflecting water below the reflections. The
# native map has no such property, so those games keep their own map.
tags_loader = LOADER.sub("  def setClass(cls)", "  def terrain_tags=(value)\n    " \
  "(@tilemap.terrain_tags = value rescue nil)\n  end\n\n  def setClass(cls)")
tags_maps = MAPS.sub("  def disposed?; false; end\n", "  def disposed?; false; end\n  attr_accessor :terrain_tags\n")
check(tags_loader != LOADER && tags_maps != MAPS, 'the v17 stand-in was not built')
check(!play([tags_loader, tags_maps], known), 'a loader that hands over terrain tags lost its own map')
loader = TilemapLoader.new(nil)
check(loader.tilemap.instance_of?(CustomTilemap), 'terrain tags: another map was chosen')
begin
  loader.terrain_tags = [1, 2]
  check(loader.tilemap.terrain_tags == [1, 2], 'the terrain tags did not reach the map')
rescue NameError => e
  check(false, "terrain tags stop the game: #{e.message[0, 60]}")
end
check($warnings.join.include?('terrain_tags='), 'no diagnostic about the missing property')
# A property that no renderer of the game knows does not decide anything.
check(play([tags_loader, MAPS], known), 'a property nobody draws changed the decision')

# Autotiles: one-frame ones reach the native map, empty slots never do.
play([LOADER, MAPS], known)
native = Array.new(7)
class << native
  attr_accessor :writes
  def []=(index, value)
    raise TypeError, 'nil autotile' if value.nil?

    (self.writes ||= []) << index
    super
  end
end
proxy = SynchronizedTilemapAutotilesInternal.allocate
proxy.instance_variable_set(:@oldat, native)
proxy.instance_variable_set(:@atframes, [[:still], [:one, :two], [nil], nil, [], [], []])
proxy.instance_variable_set(:@atframe, Array.new(7, -1))
Graphics.frame_count = 0
proxy.sync
check(native[0] == :still && native[1] == :one, 'the first autotiles are missing')
Graphics.frame_count = 15
proxy.sync
check(native[1] == :two, 'an animated autotile does not advance')
check(native.writes == [0, 1, 1], "redundant autotile writes: #{native.writes.inspect}")

check(File.read(BOOTSTRAP).include?('"pokemon_native_tilemap"'), 'the engine does not load the postload')

puts $failures == 0 ? 'PASS test_pokemon_native_tilemap' : "#{$failures} failures"
exit($failures == 0 ? 0 : 1)
