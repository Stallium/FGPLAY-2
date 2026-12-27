# ShellsGame -- "game scripts" of a synthetic RPG Maker project.
# Evaluated before the engine postload (rgss_plugin_stubs.rb), exactly where a
# real game's plugin scripts would sit. Each scenario defines some of the
# names the postload neutralises, with the values a real plugin would give
# them; main.rb then checks what the postload left. The first script of the
# project defines SHELLS_SCENARIO. Ruby 1.8.7-compatible.

# Stand-ins for the RGSS default scripts this project does not ship.
class Game_Character; end unless defined?(Game_Character)

class ShellsMap
  def initialize(horizontal, vertical)
    @horizontal = horizontal
    @vertical = vertical
  end

  def loop_horizontal?
    @horizontal
  end

  def loop_vertical?
    @vertical
  end
end

case SHELLS_SCENARIO
when 'rgss3_full'
  # TB4: values a game set before the postload.
  module Wora_NSS
    SCREENSHOT_IMAGE = true
    PREMADE_IMAGE = true
  end

  module MessageEnhance
    OK1 = true
    OB4 = :enabled
  end

  module KGC
    module BitmapExtension
      DEFAULT_MODE = 3
    end
  end

  module ZiifSaveLayoutA
    File_column = 9
    D_Story = true
  end

  class Window_ZiifSaveFile
    def draw_save_bitmap(*_args)
      raise 'the plugin would capture the screen here'
    end
  end

  # TB5: MOG Anti Lag asks Win32 for the window size.
  class Game_Event < Game_Character
    def anti_lag_initial_setup
      raise 'Win32 window metrics are not available'
    end
  end
  $game_map = ShellsMap.new(false, false)

  # B01: a Game namespace without msgbox.
  module Game; end

  # B10
  module YSE
    module PATCH_SYSTEM
      LOAD_CONFIGURATION = { :quit_fake => true, :other => 1 }
    end
  end

  # TB8: a thumbnail plugin that creates Save/ and lists its pictures.
  module DataManager
    def self.make_thumbnail
      Dir.mkdir('Save') unless File.directory?('Save')
      @thumbnails = Dir.glob('Save/*.png')
      :original
    end
  end

  # TB6, first game: the game defines its own _draw_text.
  class Bitmap
    def _draw_text(*_args)
      :game_marker
    end
  end

when 'rgss3_wrapper'
  # TB7: a draw_text wrapper (outline/shadow style) that relies on a raw
  # _draw_text it never defines.
  class Bitmap
    def draw_text(*args)
      _draw_text(*args)
      :wrapped
    end
  end

  # RB15 second case and RB16: an event class with another superclass, the
  # method kept private, a looping map and the plugin's range setting.
  module MOG_ANTI_LAG
    UPDATE_OUT_SCREEN_RANGE = 2
  end

  class Game_Event
    private

    def anti_lag_initial_setup
      raise 'Win32 window metrics are not available'
    end
  end
  $game_map = ShellsMap.new(true, false)

  # RB6: the game's own Game.msgbox stays.
  module Game
    def self.msgbox(*_args)
      :game_msgbox
    end
  end

when 'rgss2_thumbnail'
  # TB9: RGSS2 keeps the plugin's own make_thumbnail.
  module DataManager
    def self.make_thumbnail
      :original
    end
  end

when 'conflicting_shapes'
  # TB10 and RB8: names that exist with another shape are left alone.
  module Map_Saver; end

  class Cache; end

  class HN_Light; end

when 'rgss1_bare'
  # Nothing predefined: the postload leaves its shells only.
else
  raise "unknown ShellsGame scenario #{SHELLS_SCENARIO}"
end
