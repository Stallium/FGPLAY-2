# Behavioral fixture for Pokemon Uranium 1.3.2's trainer battle transition.
# The original game stays external to the repository. Evidence from the
# canonical copy:
# - 010 * Sprite_Resizer SHA-256
#   9ceaeb3b50eaa3608323e29def9d7053407ffcdafee922333c3f7a17636cacb0
# - 245 EliteBattle_EntryAnimations SHA-256
#   edf9dac948f5a1dcd7e97dbaa905dc8ccb875975efc623095b8dce57ac307c77
# The real failure occurs when ebTrainerAnimation2 assigns the result of
# Graphics.snap_to_bitmap and then reads field1.bitmap.height.

# Usage: ruby EliteBattle-native-snapshot.rb POSTLOAD [CONFIG_DIR]
# Without CONFIG_DIR a temporary one is created (Ruby 1.9.3+); pass an empty
# folder to run on Ruby 1.8.7 without the standard library.
postload = ARGV.fetch(0)
config_root = ARGV[1]
unless config_root
  require 'fileutils'
  require 'tmpdir'
  config_root = Dir.mktmpdir('rpgmr-uranium-snapshot-fixture')
  at_exit { FileUtils.remove_entry(config_root) if File.exist?(config_root) }
end
File.open(File.join(config_root, '.certified-profile'), 'w') { |f| f.write("pokemon_uranium\n") }

module MKXP
  class << self
    attr_accessor :fixture_config_root

    def managed_config_dir
      fixture_config_root
    end
  end
end
MKXP.fixture_config_root = config_root

class SnapshotBitmap
  attr_reader :height

  def initialize(height = 384)
    @height = height
  end
end

NATIVE_URANIUM_SNAPSHOT = SnapshotBitmap.new

module Graphics
  def self.__mkxp_native_snap_to_bitmap(*_args)
    NATIVE_URANIUM_SNAPSHOT
  end

  # Models Uranium's Windows-only Sprite Resizer replacement before postload.
  def self.snap_to_bitmap
    nil
  end
end

class Bitmap < SnapshotBitmap
  def initialize(*_args)
    super(384)
  end
end

class Sprite
  attr_reader :bitmap

  def bitmap=(value)
    @bitmap = value
  end
end

load postload

field = Sprite.new
field.bitmap = Graphics.snap_to_bitmap
raise 'trainer transition still received nil' if field.bitmap.nil?

source_height = field.bitmap.height / 2
raise 'trainer transition height changed' unless source_height == 192
raise 'poke snapshot alias diverged' unless Graphics.poke_snap_to_bitmap.equal?(NATIVE_URANIUM_SNAPSHOT)
raise 'mkxp snapshot alias diverged' unless Graphics.mkxp_snap_to_bitmap.equal?(NATIVE_URANIUM_SNAPSHOT)

puts 'uranium-battle-snapshot-fixture: PASS'
