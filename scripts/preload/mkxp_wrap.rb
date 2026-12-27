# mkxp_wrap.rb
# Author: Splendide Imaginarius (2022)

# Creative Commons CC0: To the extent possible under law, Splendide Imaginarius
# has waived all copyright and related or neighboring rights to mkxp_wrap.rb.
# https://creativecommons.org/publicdomain/zero/1.0/

# This preload script provides functions that existed in Ancurio's mkxp, but
# were renamed in mkxp-z, so that games (or other preload scripts) that expect
# Ancurio's function names can find them.

module MKXP
  class << self
    def data_directory(*args)
      System.data_directory(*args)
    end

    def puts(*args)
      System.puts(*args)
    end

    def raw_key_states(*args)
      states = Input.raw_key_states(*args)
      class << states
        def getbyte(byte)
          self[byte] ? 1 : 0
        end

        def setbyte(byte, val)
          self[byte] = val != 0
        end
      end
      states
    end

    def mouse_in_window(*args)
      Input.mouse_in_window(*args)
    end

    # Per-game in-game-keyboard toggle. The host app sets
    # the bridge value at session start; `pokemon_input.rb`
    # reads this to decide whether to force `USEKEYBOARDTEXTENTRY
    # = false` and surface the game's own keyboard scene.
    # Scripts calling this on engines without the binding hit
    # `NoMethodError`, so callers should `respond_to?` first.
    def use_in_game_keyboard?
      System.use_in_game_keyboard?
    end

    # Per-game state directory, set by the host outside the game
    # folder. Engine postloads use this to write runtime-detection
    # marker files.
    def managed_config_dir
      System.managed_config_dir
    end

    # MKXP.rpg_version / ruby_version / power_state are helper
    # calls that mobile builds of fan games expect, so scripts
    # using them (notably PE fangames doing
    # `if MKXP.rpg_version > 2`) keep working on mkxp-z.
    def rpg_version(*args)
      System.rpg_version(*args)
    end

    def ruby_version(*args)
      System.ruby_version(*args)
    end

    def power_state(*args)
      System.power_state(*args)
    end

    def platform(*args)
      System.platform(*args)
    end

    # Pokemon Reborn (and several other PE fangames with a
    # mobile build) gate at boot on `MKXP.plugin_version.to_i`,
    # a plugin version encoded as a 5-digit integer
    # (1.20.53 -> 12053). The check refuses to run if
    # the integer is below a hardcoded minimum. We set
    # `$joiplay = true` to route these games through their
    # mobile code path, so we also have to advertise a
    # plugin version high enough to satisfy those gates. We
    # report 99999 - well above any known minimum - so future
    # releases that bump the floor also pass without us having
    # to chase every version.
    def plugin_version
      99_999
    end

    # Pokemon Reborn's ScriptLoader pipes each script section
    # through `MKXP.apply_overrides` before `eval`. FGplay does
    # not rewrite script text, so the section comes back as is.
    def apply_overrides(*args)
      System.apply_overrides(*args)
    end
  end
end

# Some portable games choose Android key constants because the compatibility
# layer advertises $joiplay. Our numeric Input.*ex? API uses Win32 virtual keys.
# Check the complete, known three-key contract at the moment text entry opens:
# loose-script loaders may define Input long after engine postloads have run.
# Do not remap arbitrary integers (0x04 is also a legitimate mouse key), change
# $joiplay, consume Input.gets, or install a second window update/delete path.
module RPGMRTextKeyContract
  KEY_VALUES = [[:KEY_RETURN, 0x42, 0x0D],
                [:KEY_ESCAPE, 0x6F, 0x1B],
                [:KEY_BACKSPACE, 0x04, 0x08]].freeze unless const_defined?(:KEY_VALUES)

  def self.normalize!
    return unless $joiplay && defined?(System) &&
      System.respond_to?(:platform) && System.platform == 'iOS'
    return unless KEY_VALUES.all? { |entry|
      Input.const_defined?(entry[0]) && Input.const_get(entry[0]) == entry[1]
    }
    KEY_VALUES.each do |entry|
      Input.send(:remove_const, entry[0])
      Input.const_set(entry[0], entry[2])
    end
  end
end

if defined?(Input) && Input.respond_to?(:text_input=)
  class << Input
    unless method_defined?(:rpgmr_text_input_without_key_contract=)
      alias_method :rpgmr_text_input_without_key_contract=, :text_input=
      def text_input=(enabled)
        RPGMRTextKeyContract.normalize! if enabled
        self.rpgmr_text_input_without_key_contract = enabled
      end
    end
  end
end
