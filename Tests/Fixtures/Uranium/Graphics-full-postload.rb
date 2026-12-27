# Exercises the complete shipped postload. Ruby 1.8 syntax is intentional.
postload, config_root, mode = ARGV
if mode == 'legacy'
  class Module
    undef_method :prepend if method_defined?(:prepend) || private_method_defined?(:prepend)
    private :include
  end
  raise 'legacy include must be private' unless Module.private_method_defined?(:include)
  raise 'legacy prepend still available' if String.respond_to?(:prepend, true)
end

module MKXP
  class << self
    attr_accessor :fixture_config_root
    def managed_config_dir; fixture_config_root; end
  end
end
MKXP.fixture_config_root = config_root
File.open(File.join(config_root, '.certified-profile'), 'w') { |f| f.write("pokemon_uranium\n") }
File.open(File.join(config_root, 'ACE.PNG'), 'w') { |f| f.write('fixture') }

class Bitmap
  attr_reader :width, :height, :path
  def initialize(path = nil); @width, @height, @path = 512, 384, path; end
end
NATIVE_SNAPSHOT = Bitmap.new
module Graphics
  def self.width; 512; end
  def self.height; 384; end
  def self.snap_to_bitmap; nil; end
  def self.__mkxp_native_snap_to_bitmap(*args); NATIVE_SNAPSHOT; end
  def self.resize_screen(w, h); [w, h]; end
  def self.play_movie(path); path; end
end
class Sprite
  attr_reader :bitmap
  def bitmap=(value); @bitmap = value; end
end
class Plane < Sprite; end
module PokeBattle_BallAnimationMixin
  def ballTracksHand(ball, trainer, safari = false); [:original, trainer.bitmap.height]; end
end
class BallAnimation
  include PokeBattle_BallAnimationMixin
end
module GameData
  class TrainerType
    def self.check_file(*args); nil; end
    def self.try_get(type); Struct.new(:id, :id_number).new(:ACE, 7); end
  end
end

load postload
raise 'native snapshot restoration failed' unless Graphics.snap_to_bitmap.equal?(NATIVE_SNAPSHOT)
raise 'poke snapshot differs' unless Graphics.poke_snap_to_bitmap.equal?(NATIVE_SNAPSHOT)
raise 'mkxp snapshot differs' unless Graphics.mkxp_snap_to_bitmap.equal?(NATIVE_SNAPSHOT)
raise 'dimensions alias failed' unless [Graphics.poke_width, Graphics.poke_height] == [512, 384]
raise 'graphics path dimensions missing' unless ['Graphics/test'.width, 'Graphics/test'.height] == [512, 384]
begin
  'ordinary'.width
  raise 'ordinary strings unexpectedly have graphics dimensions'
rescue NoMethodError
end
[Sprite, Plane].each do |klass|
  obj = klass.new
  obj.bitmap = 'Graphics/test'
  raise 'path setter not installed' unless obj.bitmap.is_a?(Bitmap) && obj.bitmap.path == 'Graphics/test'
  original = Bitmap.new
  obj.bitmap = original
  raise 'existing bitmap changed' unless obj.bitmap.equal?(original)
  obj.bitmap = ''
  raise 'empty path not cleared' unless obj.bitmap.nil?
  obj.bitmap = nil
  raise 'nil path not preserved' unless obj.bitmap.nil?
end
trainer = Sprite.new
raise 'nil bitmap guard missing' unless BallAnimation.new.ballTracksHand(nil, trainer) == [-6, 202]
trainer.bitmap = NATIVE_SNAPSHOT
raise 'valid bitmap transition changed' unless BallAnimation.new.ballTracksHand(nil, trainer) == [:original, 384]
class LateBallAnimation
  include PokeBattle_BallAnimationMixin
end
raise 'late include guard missing' unless LateBallAnimation.new.ballTracksHand(nil, nil) == [-6, 202]
resolved = GameData::TrainerType.check_file(:ACE, config_root + '/')
raise 'trainer casefold fallback missing' unless resolved == File.join(config_root, 'ACE')
# A second load must not stack another layer on String (or anything else).
string_layers_before_reload = String.ancestors.length
load postload
raise 'postload reload stacked another String layer' unless String.ancestors.length == string_layers_before_reload
raise 'reload changed graphics path dimensions' unless ['Graphics/test'.width, 'Graphics/test'.height] == [512, 384]
raise 'reload broke snapshot' unless Graphics.snap_to_bitmap.equal?(NATIVE_SNAPSHOT)
puts 'graphics-full-postload: PASS (' + mode.to_s + ', Ruby ' + RUBY_VERSION + ')'
