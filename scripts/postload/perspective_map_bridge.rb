# perspective_map_bridge.rb
#
# Some RPG Maker XP games draw tilted, rotating world maps (pseudo-3D
# "Mode 7" with relief, textured walls and camera-facing sprites) through a
# script that defines a module named HM7. Its helpers hand the pixel work to
# a Windows DLL through Win32API, which iOS cannot load. The engine provides
# the same nine operations natively as HM7::Native
# (binding/perspective-binding.cpp, src/perspective).
#
# This postload runs after every game script and before Main. When the game
# defines that contract it points the game's helpers at the native module;
# when it does not, it does nothing at all: no log line, no new method, no
# global, nothing that runs per frame.
#
# It must parse and run on Ruby 1.8.7, 1.9.3 and 3.1, and it runs in every
# RGSS1 profile, generic_xp_* included (binding/script-bootstrap.cpp).
# Everything happens inside one lambda, so a game without the contract does
# not even get a new constant.

lambda do
  next unless defined?(HM7) && HM7.is_a?(Module)
  next unless defined?(HM7::Native) && HM7::Native.is_a?(Module)
  native = HM7::Native
  next unless native.const_defined?(:AVAILABLE) && native::AVAILABLE == true

  # Names are interoperability facts: the Win32API handles a game keeps
  # under HM7 for each DLL export, and the helpers it calls.
  handle_names = %w(Compute_M7 Draw_Heightmap Draw_Textureset Apply_Lighting
                    Draw_Map_Tileset Refresh_Map_Tileset Render_HM7
                    Apply_Opacity Apply_Zoom)
  helper_names = %w(compute_m7 draw_heightmap draw_textureset apply_lighting
                    draw_map_tileset refresh_map_tileset render_hm7
                    apply_opacity apply_zoom)

  # Decide before installing anything: afterwards HM7 answers to every
  # helper. Module#constants lists only the module's own constants (strings
  # on 1.8, symbols later), so a top-level constant cannot fool the test.
  own_constants = HM7.constants.map { |name| name.to_s }
  handles_found = handle_names.select { |name| own_constants.include?(name) }
  signal = if !handles_found.empty?
             "constants #{handles_found.join(', ')}"
           elsif HM7.respond_to?(:render_hm7) || HM7.respond_to?(:draw_map_tileset)
             'helper methods'
           end
  next if signal.nil?

  # Wall layers: later script versions (the ones that also have apply_zoom)
  # stack wall bands from the base of the column. A value the game set
  # itself is kept.
  mode_set_by_game = native.constants.map { |name| name.to_s }.include?('WALL_LAYER_MODE')
  if mode_set_by_game
    mode_note = "#{native::WALL_LAYER_MODE.inspect} set by the game"
  else
    mode = HM7.respond_to?(:apply_zoom) ? :bottom_cumulative : :top_cumulative
    native.const_set(:WALL_LAYER_MODE, mode)
    mode_note = "#{mode.inspect} (game #{mode == :bottom_cumulative ? 'has' : 'lacks'} apply_zoom)"
  end

  # Point every helper at its native twin; arguments pass through as they
  # are, including the optional layer count of later versions.
  singleton = class << HM7; self; end
  helper_names.each do |helper|
    singleton.send(:define_method, helper) do |*arguments|
      native.__send__(helper, *arguments)
    end
  end

  $mkxp_hm7_native = true
  if defined?(MKXP) && MKXP.respond_to?(:puts)
    MKXP.puts("[hm7-shim] native renderer installed for the HM7 contract " \
              "(#{signal}); wall layers #{mode_note}")
  end
end.call
