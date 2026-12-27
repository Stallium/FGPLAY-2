# Behaviour tests for scripts/postload/pokemon_input.rb (FGplay 2 input layer).
#
# The launch profile is read when the layer loads, so every scenario runs in
# its own Ruby process against the simulated engine of input_layer_harness.rb.
#
#   ruby tools/test_input_layer.rb               run every scenario
#   ruby tools/test_input_layer.rb list          print scenario names
#   ruby tools/test_input_layer.rb NAME [FILE]   run one scenario (optionally
#                                                against another postload)
#
# "Run every scenario" starts each one with $INPUT_LAYER_RUBY (default: ruby).
# Scripts/ios-engine/test-input-layer.py runs them on the engine's Ruby 1.8.7
# and 3.1 validators.

load File.join(File.dirname(__FILE__), 'input_layer_harness.rb')

module InputLayerScenarios
  H = InputLayerHarness

  def self.check(condition, message)
    H.check(condition, message)
  end

  def self.c_button
    Input::C
  end

  # A game whose Input module was replaced before the postload (Essentials
  # <= 18): its own methods answer :game_* until the layer routes them.
  def self.replace_with_game_input
    class << Input
      def press?(key)
        :game_press
      end

      def update
        InputLayerHarness.note(:game_update, nil)
        nil
      end

      def releaseex?(key)
        :game_release
      end
    end
  end

  #--- loading and profile --------------------------------------------------------

  # CP-01: Africanvs asks for keys while Scripts.rxdata is still loading.
  def self.scenario_africanvs_before_pokemon_system
    H.define_mkxp('pokemon_africanvs')
    $PokemonSystem = nil
    H.define_input
    replace_with_game_input
    H.load_layer
    check(H.counts[:engine_update] == 0, 'loading must not take a snapshot')
    Input.update
    check(H.counts[:engine_update] == 1, 'Input.update must reach the engine once')
    check(H.counts[:game_update] == 1, 'the game update must run after it')
    H.answers[:engine_press?] = { 13 => true }
    check(Input.press?(13) == true, 'press? must answer from the engine')
  end

  # CP-02: no MKXP helpers, no profile: nothing is routed, nothing raises.
  def self.scenario_without_mkxp_helpers
    H.define_system_log
    $PokemonSystem = nil
    H.define_input
    replace_with_game_input
    H.load_layer
    check(Input.press?(13) == :game_press, 'routing installed without a reason')
    Input.update
    check(H.counts[:game_update] == 1 && H.counts[:engine_update] == 0,
          'plain update must stay the game one')
    check(H.counts[:engine_pointer_events] == 1,
          'touch batch must be read after the update')
  end

  # CP-02: no MKXP helpers but an Essentials game state: routing installs.
  def self.scenario_without_mkxp_but_essentials
    H.define_system_log
    $PokemonSystem = Object.new
    H.define_input
    replace_with_game_input
    H.load_layer
    H.answers[:engine_press?] = { 13 => true }
    check(Input.press?(13) == true, '$PokemonSystem alone must enable routing')
  end

  # CP-02: helpers present but no managed directory, no Graphics, no game
  # classes and no touch channel.
  def self.scenario_without_managed_dir_or_classes
    H.define_mkxp(nil)
    H.managed_dir = nil
    $PokemonSystem = nil
    H.define_input
    H.drop_engine_function(:engine_pointer_events)
    replace_with_game_input
    H.load_layer
    Input.update
    check(Input.press?(13) == :game_press, 'empty profile must not route')
    check(H.counts[:game_update] == 1, 'update must be left alone')
  end

  # CP-04: the profile file is trimmed; Realidea's mouse follows the snapshot.
  def self.scenario_profile_is_trimmed
    H.define_mkxp("pokemon_realidea\n")
    $PokemonSystem = nil
    H.define_input
    mouse = Object.new
    def mouse.update
      InputLayerHarness.note(:mouse_update, nil)
    end
    $mouse = mouse
    class << Input
      alias_method :update_mouse, :update

      def update
        $mouse.update if defined?($mouse) && $mouse
        update_mouse
      end
    end
    H.load_layer
    H.calls.clear
    Input.update
    order = H.calls.map { |call| call[0] }.select do |name|
      name == :engine_update || name == :mouse_update
    end
    check(order == [:engine_update, :mouse_update],
          'Realidea order must be snapshot then mouse: ' + order.inspect)
  end

  # CP-05: Essentials state without a profile installs routing.
  def self.scenario_essentials_without_profile
    H.define_mkxp(nil)
    $PokemonSystem = Object.new
    H.define_input
    replace_with_game_input
    H.load_layer
    H.answers[:engine_press?] = { 13 => true }
    check(Input.press?(13) == true, 'routing must follow $PokemonSystem')
    Input.update
    check(H.counts[:engine_update] == 1 && H.counts[:game_update] == 1,
          'update must be the routed one, then the game one')
  end

  # CP-05 / CP-15 / R19: plain RGSS keeps its Input; only update and
  # trigger? learn about taps, native first.
  def self.scenario_plain_rgss_touch_only
    H.define_mkxp(nil)
    $PokemonSystem = nil
    H.define_input
    H.define_essentials_window
    class << Input
      def press?(key)
        :plain_press
      end
    end
    H.load_layer
    window = SpriteWindow_Selectable.new
    H.calls.clear
    H.tap('plain', 145, 105)
    names = H.calls.map { |call| call[0] }
    check(names == [:engine_update, :engine_pointer_events],
          'native snapshot must come before the touch batch: ' + names.inspect)
    window.update
    check(window.index == 1, 'tap must select the entry under the finger')
    check(Input.trigger?(c_button) && !Input.trigger?(c_button),
          'the tap must confirm exactly once')
    check(Input.press?(13) == :plain_press, 'other methods must stay untouched')
    H.frame([])
    check(H.counts[:engine_update] == 2, 'one native update per Input.update')
  end

  #--- routing ----------------------------------------------------------------------

  # CP-06 / R10: one engine call per query, same argument, same answer.
  def self.scenario_forwards_engine_answers
    H.define_mkxp('pokemon_z')
    $PokemonSystem = nil
    H.define_input
    pairs = [[:press?, :engine_press?], [:repeat?, :engine_repeat?],
             [:pressex?, :engine_pressex?], [:triggerex?, :engine_triggerex?],
             [:repeatex?, :engine_repeatex?]]
    pairs.each_with_index do |pair, n|
      H.answers[pair[1]] = { 13 => 'int' + n.to_s, :BACKSPACE => 'sym' + n.to_s,
                             0x41 => 'vk' + n.to_s }
    end
    H.load_layer
    pairs.each_with_index do |pair, n|
      [[13, 'int'], [:BACKSPACE, 'sym'], [0x41, 'vk']].each do |key, prefix|
        H.calls.clear
        answer = Input.__send__(pair[0], key)
        check(answer == prefix + n.to_s, pair[0].to_s + ' changed the answer')
        check(H.calls == [[pair[1], key]],
              pair[0].to_s + ' must call the engine once: ' + H.calls.inspect)
      end
    end
  end

  # CP-07: two updates, two snapshots, no Win32 traffic.
  def self.scenario_update_counts
    H.define_mkxp('pokemon_z')
    $PokemonSystem = Object.new
    H.define_input
    H.define_win32api
    H.load_layer
    Input.update
    Input.update
    check(H.counts[:engine_update] == 2, 'expected two native updates')
    check(H.win32_calls == 0, 'Input.update must not use Win32 functions')
  end

  # CP-09 / CP-11 / R15: Realidea keeps the engine's mouse counters.
  def self.scenario_realidea_mouse_counters
    H.define_mkxp('pokemon_realidea')
    $PokemonSystem = nil
    H.define_input
    replace_with_game_input
    H.answers[:engine_repeatcount] = { 1 => 7 }
    [:engine_pressex?, :engine_triggerex?, :engine_repeatex?,
     :engine_releaseex?].each { |name| H.answers[name] = { 1 => true } }
    H.load_layer
    check(Input.repeatcount(1) == 7, 'Realidea repeatcount must be native')
    check(Input.releaseex?(1) == true, 'Realidea releaseex? must be native')
    check(Input.pressex?(1) && Input.triggerex?(1) && Input.repeatex?(1),
          'left mouse button must be bridged')
    check(Input.pressex?(2) == false, 'other codes must stay false')
  end

  # CP-08 / CP-09 / R13 / R15 for any other profile.
  def self.scenario_other_profile_counters
    H.define_mkxp('pokemon_z')
    $PokemonSystem = nil
    H.define_input
    replace_with_game_input
    H.answers[:engine_repeatcount] = { 1 => 7 }
    mouse = Object.new
    def mouse.update
      InputLayerHarness.note(:mouse_update, nil)
    end
    $mouse = mouse
    H.load_layer
    Input.update
    check(H.counts[:mouse_update] == 0, 'only the game refreshes its $mouse')
    [1, :A, nil, 'x'].each do |key|
      check(Input.repeatcount(key) == 0, 'repeatcount must be 0 outside Realidea')
    end
    check(Input.releaseex?(1) == :game_release,
          'releaseex? must stay the game one outside Realidea')
    [[0x41], ['text'], [], [nil, 2]].each do |arguments|
      check(!H.raises? { Input.updateKeyState(*arguments) },
            'updateKeyState must accept ' + arguments.inspect)
    end
  end

  # CP-10 / R14: Essentials 21 passes an argument to dir4.
  def self.scenario_direction_arguments
    H.define_mkxp('pokemon_nova')
    $PokemonSystem = nil
    H.define_input
    H.answers[:engine_dir4] = 6
    H.answers[:engine_dir8] = 9
    H.load_layer
    check(Input.dir4 == 6 && Input.dir4(true) == 6 && Input.dir4(1, 2) == 6,
          'dir4 must ignore extra arguments')
    check(Input.dir8 == 9 && Input.dir8(false) == 9, 'dir8 must ignore arguments')
  end

  # CP-12 / R16: aliases taken later still reach the routed methods.
  def self.scenario_later_aliases
    H.define_mkxp('pokemon_z')
    $PokemonSystem = nil
    H.define_input
    H.load_layer
    meta = class << Input; self; end
    names = [:update, :press?, :trigger?, :repeat?, :dir4, :dir8, :pressex?,
             :triggerex?, :repeatex?, :repeatcount, :updateKeyState]
    names.each do |name|
      check(meta.public_method_defined?(name), name.to_s + ' must stay public')
    end
    class << Input
      alias_method :later_update, :update
      alias_method :later_repeatcount, :repeatcount
      alias_method :later_triggerex?, :triggerex?
      alias_method :later_trigger?, :trigger?
    end
    H.answers[:engine_triggerex?] = { 8 => true }
    H.answers[:engine_trigger?] = { 13 => true }
    Input.later_update
    check(H.counts[:engine_update] == 1, 'aliased update must snapshot once')
    check(Input.later_repeatcount(1) == Input.repeatcount(1), 'repeatcount alias')
    check(Input.later_triggerex?(8) == true, 'triggerex? alias')
    check(Input.later_trigger?(13) == true, 'trigger? alias')
  end

  # CP-13 / R17: an engine without a needed function keeps the game Input.
  def self.scenario_missing_engine_function
    H.define_mkxp('pokemon_z')
    $PokemonSystem = nil
    H.define_input
    H.drop_engine_function(:engine_dir4)
    H.drop_engine_function(:engine_pointer_events)
    replace_with_game_input
    H.load_layer
    Input.update
    check(H.counts[:game_update] == 1 && H.counts[:engine_update] == 0,
          'update must stay the game one')
    check(Input.press?(13) == :game_press, 'nothing may be routed')
    check(H.logged?('engine_dir4'), 'the missing function must be logged')
  end

  # R17 + R19: routing impossible but taps still work through update.
  def self.scenario_missing_function_keeps_touch
    H.define_mkxp('pokemon_z')
    $PokemonSystem = nil
    H.define_input
    H.drop_engine_function(:engine_dir8)
    H.define_essentials_window
    replace_with_game_input
    H.load_layer
    window = SpriteWindow_Selectable.new
    H.tap('fallback', 145, 105)
    window.update
    check(H.counts[:game_update] == 1, 'game update must still run')
    check(Input.trigger?(c_button), 'touch must still confirm')
  end

  # CP-14 / R18: loose-script games define Input on top of the layer.
  def self.scenario_loader_defines_input_later
    H.define_mkxp('pokemon_relict')
    $PokemonSystem = nil
    H.define_input
    H.load_layer
    class << Input
      alias_method :game_base_update, :update
      alias_method :game_base_trigger?, :trigger?

      def update
        game_base_update
        InputLayerHarness.note(:game_update, nil)
      end

      def trigger?(button)
        game_base_trigger?(button)
      end
    end
    H.calls.clear
    Input.update
    names = H.calls.map { |call| call[0] }
    check(names.first == :engine_update && names.last == :game_update,
          'game code must run after the snapshot: ' + names.inspect)
    check(H.counts[:engine_update] == 1, 'exactly one native update')
    H.answers[:engine_trigger?] = { 13 => true }
    check(Input.trigger?(13) == true, 'later trigger? must reach the routing')
  end

  def self.define_graphics
    graphics = Module.new
    Object.const_set(:Graphics, graphics)
    class << graphics
      def update
        InputLayerHarness.note(:graphics_update, nil)
        nil
      end
    end
  end

  # A game whose single script section loads every Data/Scripts/*.rb file
  # (Pokemon Edicion Sombria): its classes and its own Input module appear
  # after the postload, and the first frame installs the layer again.
  def self.scenario_loose_loader_replaces_input
    H.define_mkxp('generic_essentials_v16')
    $PokemonSystem = nil
    H.define_input
    define_graphics
    H.load_layer
    check(H.logged?('installs again on the first frame'), 'late start-up must be armed: ' + H.logs.inspect)

    Object.const_set(:Game_Temp, Class.new)
    replace_with_game_input
    define_text_window
    check(Input.press?(13) == :game_press, 'the game Input must replace the routing first')

    Graphics.update
    check(H.counts[:graphics_update] == 1, 'the frame itself must still run')
    H.answers[:engine_press?] = { 13 => true }
    check(Input.press?(13) == true, 'the first frame must route Input again')
    Input.update
    check(H.counts[:engine_update] == 1 && H.counts[:game_update] == 1,
          'update must be the routed one again, then the game one')
    window = Window_TextEntry_Keyboard.new(3)
    H.answers[:engine_triggerex?] = { :BACKSPACE => true }
    check(window.update.nil? && window.deletes == 1,
          'Backspace must reach the late text window')
    check(H.logged?('installed again', 'frame 1'), 'late install must be logged')

    150.times { Graphics.update }
    check(H.counts[:graphics_update] == 151, 'every frame must run once')
    check(H.logs.select { |line| line.include?('installed again') }.length == 2,
          'the layer installs again only twice: ' + H.logs.inspect)
  end

  # Games packed in Scripts.rxdata already have their classes: no wrapper.
  def self.scenario_packed_scripts_keep_graphics_update
    H.define_mkxp('pokemon_z')
    $PokemonSystem = nil
    Object.const_set(:Game_Temp, Class.new)
    H.define_input
    define_graphics
    H.load_layer
    check(!Graphics.respond_to?(:fgp2_before_late_boot_update),
          'Graphics.update must stay native for packed scripts')
    check(!H.logged?('installs again'), 'no late start-up for packed scripts')
  end

  # The keys a game adds to Input.update work, and see the press of this frame.
  def self.scenario_game_keys_run_after_the_snapshot
    H.define_mkxp('pokemon_z')
    $PokemonSystem = nil
    H.define_input
    class << Input
      alias_method :update_KGC_ScreenCapture, :update

      def update
        update_KGC_ScreenCapture
        InputLayerHarness.note(:capture, nil) if trigger?(Input::F8)
        InputLayerHarness.note(:menu, nil) if trigger?(Input::F7)
      end
    end
    H.load_layer
    H.answers[:engine_trigger?] = { 28 => true }
    H.calls.clear
    Input.update
    names = H.calls.map { |call| call[0] }
    check(names.index(:engine_update) < names.index(:capture),
          'the game keys must follow the snapshot: ' + names.inspect)
    check(H.counts[:engine_update] == 1, 'the keys must be read once per frame')
    check(H.counts[:capture] == 1 && H.counts[:menu] == 0, 'only F8 was pressed')
    Input.engine_update
    Input.update
    check(H.counts[:engine_update] == 3, 'no update may be skipped afterwards')
  end

  # A menu that the game opens from its own update reads the keys as usual.
  def self.scenario_game_loop_inside_its_update
    H.define_mkxp('pokemon_z')
    $PokemonSystem = nil
    H.define_input
    class << Input
      alias_method :base_update, :update

      def update
        base_update
        return if @open || !trigger?(Input::F7)
        @open = true
        3.times { Input.update }
      end
    end
    H.load_layer
    H.answers[:engine_trigger?] = { 27 => true }
    Input.update
    check(H.counts[:engine_update] == 4, 'every nested frame must read the keys: ' +
          H.counts[:engine_update].to_s)
  end

  # A mistake in the game's code neither stops the game nor loses keys.
  def self.scenario_game_update_that_fails
    H.define_mkxp('pokemon_z')
    $PokemonSystem = nil
    H.define_input
    class << Input
      def update
        raise 'no such library'
      end
    end
    H.load_layer
    H.answers[:engine_trigger?] = { 13 => true }
    3.times { Input.update }
    check(H.counts[:engine_update] == 3, 'the engine must keep reading keys')
    check(Input.trigger?(13) == true, 'the keys must keep answering')
    check(H.logs.select { |line| line.include?('no such library') }.length == 1,
          'the mistake is written down once')
  end

  # Turbos that raise the frame rate: never on top of the fast-forward.
  def self.scenario_frame_rate_turbo
    H.define_mkxp('pokemon_z')
    $PokemonSystem = nil
    H.define_input
    class << Input
      alias_method :base_update, :update

      def update
        base_update
        return unless trigger?(Input::ALT)
        Graphics.frame_rate = Graphics.frame_rate == 40 ? 100 : 40
      end
    end
    H.load_layer
    press_alt = lambda do
      H.answers[:engine_trigger?] = { 23 => true }
      Input.update
      H.answers[:engine_trigger?] = {}
    end
    press_alt.call
    check(Graphics.frame_rate == 100, 'ALT must start the game turbo')
    Input.update
    check(Graphics.frame_rate == 100, 'the turbo must stay on')
    check(Graphics.own_turbo == true, 'the turbo must win over a fixed rate')
    H.fast_forward = true
    Input.update
    check(Graphics.frame_rate == 40, 'the fast-forward must replace the turbo')
    check(Graphics.own_turbo == false, 'a fixed rate must come back')
    press_alt.call
    check(Graphics.frame_rate == 40, 'ALT must not add to the fast-forward')
    H.fast_forward = false
    press_alt.call
    check(Graphics.frame_rate == 100, 'ALT must work again afterwards')
    press_alt.call
    check(Graphics.frame_rate == 40, 'ALT must stop the game turbo')
    check(Graphics.own_turbo == false, 'a fixed rate must come back with ALT')
  end

  # Turbos with a list of speeds also keep a clock: only their own key may
  # take them back to the first one.
  def self.scenario_speed_list_turbo
    H.define_mkxp('pokemon_z')
    $PokemonSystem = nil
    $GameSpeed = 0
    $CanToggle = true
    H.define_input
    class << Input
      alias_method :base_update, :update

      def update
        base_update
        return unless $CanToggle && trigger?(Input::ALT)
        $GameSpeed += 1
        return if $GameSpeed < 3
        $GameSpeed = 0
        InputLayerHarness.note(:clock_moved, nil)
      end
    end
    H.load_layer
    H.answers[:engine_trigger?] = { 23 => true }
    Input.update
    H.answers[:engine_trigger?] = {}
    check($GameSpeed == 1, 'ALT must choose the next speed')
    H.fast_forward = true
    Input.update
    check($GameSpeed == 0 && H.counts[:clock_moved] == 1,
          'the game itself must return to the first speed')
    check(H.counts[:engine_update] == 2, 'the layer never reads the keys twice')
    check(!Input.trigger?(23), 'the layer lets go of the key')

    # A battle that sets a speed where the game does not let it change.
    $CanToggle = false
    $GameSpeed = 2
    5.times { Input.update }
    check($GameSpeed == 2, 'the game decides when its turbo may change')
    check(H.counts[:engine_update] == 7, 'one read per frame')
  end

  # The same turbo on the spare key, which these games give to another
  # button, and a clock that runs as fast as the game.
  def self.scenario_spare_key_turbo
    H.define_mkxp('pokemon_z')
    $PokemonSystem = nil
    $GameSpeed = 0
    $CanToggle = true
    $seconds = 100
    H.define_input
    Input.const_set(:AUX1, 17)
    unless defined?(System)
      Object.const_set(:System, Module.new)
    end
    class << System
      def uptime
        [1, 1.5, 2][$GameSpeed] * $seconds
      end
    end
    class << Input
      alias_method :base_update, :update

      def update
        base_update
        return unless $CanToggle && trigger?(Input::AUX1)
        $GameSpeed += 1
        $GameSpeed = 0 if $GameSpeed >= 3
      end
    end
    H.load_layer
    Input.update
    # The game starts its own turbo in a scene.
    $GameSpeed = 2
    check(System.uptime == 200, 'the clock of the game follows its speed')
    H.fast_forward = true
    Input.update
    check($GameSpeed == 0, 'the spare key must stop the turbo of the game')
    check(System.uptime == 200, 'the clock must not go back')
    $seconds += 5
    check(System.uptime == 205, 'the clock must go on at the first speed')
    $GameSpeed = 2
    2.times { Input.update }
    check($GameSpeed == 0 && System.uptime == 310,
          'the clock must not go back the second time either')
    $GameSpeed = 1
    $CanToggle = false
    Input.update
    check($GameSpeed == 1, 'the game decides when its turbo may change')
    check(!Input.trigger?(17), 'the layer lets go of the key')
  end

  # Newer Essentials: the classes are there, the plugins come after the layer.
  def self.define_later_plugins_game
    H.define_mkxp('pokemon_z')
    $PokemonSystem = nil
    Object.const_set(:Game_Temp, Class.new)
    Object.const_set(:PluginManager, Module.new)
    H.define_input
    define_graphics
    class << Input
      alias_method :update_KGC_ScreenCapture, :update

      def update
        update_KGC_ScreenCapture
        InputLayerHarness.note(:capture, nil) if trigger?(Input::F8)
      end
    end
    H.load_layer
  end

  # One plugin replaces the update of the game and another one wraps it.
  def self.scenario_plugin_replaces_update
    $GameSpeed = 0
    define_later_plugins_game
    Input.const_set(:AUX1, 17)
    class << Input
      def update
        update_KGC_ScreenCapture
        InputLayerHarness.note(:capture, nil) if trigger?(Input::F8)
        return unless trigger?(Input::AUX1)
        $GameSpeed += 1
        $GameSpeed = 0 if $GameSpeed >= 3
      end
      alias_method :speedup_update, :update

      def update
        speedup_update
        InputLayerHarness.note(:saved_speed, nil)
      end
    end
    Graphics.update
    check(H.logged?('plugins loaded', 'frame 1'),
          'the update of the plugin must be taken back: ' + H.logs.inspect)
    H.answers[:engine_trigger?] = { 28 => true }
    H.calls.clear
    Input.update
    check(H.counts[:engine_update] == 1, 'the keys must be read once per frame')
    check(H.counts[:capture] == 1 && H.counts[:saved_speed] == 1,
          'each plugin must run once: ' + H.calls.inspect)
    H.answers[:engine_trigger?] = {}
    $GameSpeed = 2
    Input.update
    check($GameSpeed == 2, 'without the fast-forward the turbo stays')
    H.fast_forward = true
    Input.update
    check($GameSpeed == 0, 'the fast-forward must stop the turbo of a plugin')
    150.times { Graphics.update }
    check(H.counts[:graphics_update] == 151, 'every frame must run once')
    check(H.logs.select { |line| line.include?('installed again') }.length == 1,
          'nothing to take back the second time: ' + H.logs.inspect)
  end

  # A plugin that calls the update it found, which is the one of the layer.
  def self.scenario_plugin_wraps_update
    define_later_plugins_game
    class << Input
      alias_method :turbo_update, :update

      def update
        turbo_update
        InputLayerHarness.note(:turbo, nil) if trigger?(Input::ALT)
      end
    end
    H.answers[:engine_trigger?] = { 28 => true, 23 => true }
    Input.update
    check(H.counts[:engine_update] == 1 && H.counts[:capture] == 1 &&
          H.counts[:turbo] == 1, 'the plugin works before the first frame')
    Graphics.update
    2.times { Input.update }
    check(H.counts[:engine_update] == 3, 'one read per frame')
    check(H.counts[:capture] == 3, 'the update of the game must go on')
    check(H.counts[:turbo] == 3, 'the plugin must run once per frame')
  end

  # CP-03 / R5: evaluating the layer twice changes nothing.
  def self.scenario_reload_is_idempotent
    H.define_mkxp('pokemon_z')
    $PokemonSystem = Object.new
    H.define_input
    H.define_essentials_window
    H.load_layer
    H.load_layer
    check(!H.logged?('not installed'), 'reload raised: ' + H.logs.inspect)
    window = SpriteWindow_Selectable.new
    H.tap('reload', 145, 105)
    check(H.counts[:engine_update] == 1, 'one native update after reload')
    result = window.update
    check(result == :base_result && window.updates == 1,
          'original update must run once')
    check(Input.trigger?(c_button) && !Input.trigger?(c_button),
          'adapter must confirm once')
  end

  # CP-80 / R52: a Win32 frame synchroniser and the routed update coexist.
  def self.scenario_win32_frame_sync
    H.define_mkxp('pokemon_africanvs')
    $PokemonSystem = nil
    H.define_input
    graphics = Module.new
    Object.const_set(:Graphics, graphics)
    class << graphics
      attr_accessor :frame_count
    end
    graphics.frame_count = 0
    H.load_layer
    sync_frame = nil
    sync = lambda do
      unless sync_frame == Graphics.frame_count
        Input.engine_update
        sync_frame = Graphics.frame_count
      end
    end
    sync.call
    check(H.counts[:engine_update] == 1, 'synchroniser snapshot')
    5.times do
      Graphics.frame_count += 1
      before = H.counts[:engine_update]
      Input.update
      check(H.counts[:engine_update] - before == 1,
            'one snapshot per frame without Win32 polling')
    end
  end

  #--- touch channel --------------------------------------------------------------

  # CP-17 / CP-22 / CP-26: rows, ignored rows, resolution and cancel lines.
  def self.scenario_touch_batch_rows
    H.define_mkxp('pokemon_z')
    $PokemonSystem = nil
    H.define_input
    H.load_layer
    H.frame([[0, 145, 105, 145, 105, 's1', false],
             [2, 145, 105, 145, 105, 's1', false],
             [2, 1, 1, 1, 1, 'short'],
             [2, 5, 5, 5, 5, '', false],
             [2, 6, 6, 6, 6, nil, false],
             nil])
    check(!H.logged?('batch rejected'), 'ignored rows must not reject the batch')
    H.frame([])
    check(H.logged?('sequence=s1', 'adapter=none', 'consumed=false'),
          'unclaimed tap must be reported next frame: ' + H.logs.inspect)
    check(!H.logged?('sequence=short') && !H.logged?('sequence= '),
          'short or empty rows must be ignored')
    H.frame([[0, 20, 20, 20, 20, 'c1', false], [3, 20, 20, 20, 20, 'c1', false]])
    check(H.logged?('sequence=c1', 'phase=cancelled'),
          'cancellation must be logged when read')
    check(!Input.trigger?(c_button), 'a cancellation never confirms')
  end

  # CP-19 / CP-20 / CP-21 / CP-25: tokens.
  def self.scenario_touch_tokens
    H.define_mkxp('pokemon_z')
    $PokemonSystem = nil
    H.define_input
    H.define_essentials_window
    define_message_probe
    H.load_layer
    window = SpriteWindow_Selectable.new
    message = SpriteWindow_Selectable.new
    message.active = false

    H.tap('t1', 145, 105)
    window.update
    check(window.index == 1, 'tap selects entry 1')
    check(!Input.trigger?(Input::B), 'B must not take a C token')
    check(Input.trigger?(c_button), 'first C query gets the token')
    check(!Input.trigger?(c_button), 'second C query gets nothing')

    # The tap is resolved; a message in the same frame cannot take it again.
    $harness_message_answer = nil
    pbMessageDisplay(message, 'text')
    check($harness_message_answer == false, 'a resolved tap was used twice')

    H.tap('t2', 145, 105)
    window.update
    H.answers[:engine_trigger?] = { 13 => true }
    check(Input.trigger?(c_button) && Input.trigger?(c_button),
          'native answer must come first')
    H.answers[:engine_trigger?] = {}
    check(Input.trigger?(c_button), 'the native answer must not use the token')
    check(!Input.trigger?(c_button), 'token consumed once')

    H.tap('t3', 145, 105)
    window.update
    H.frame([])
    check(!Input.trigger?(c_button), 'tokens expire with the frame')

    window.index = 0
    rows = H.touch_rows('first', 145, 105) + H.touch_rows('second', 145, 140)
    H.frame(rows)
    window.update
    check(window.index == 1, 'the first tap of the batch wins')
    check(Input.trigger?(c_button) && !Input.trigger?(c_button),
          'one token per window update')
    H.frame([])
    check(H.logged?('sequence=second', 'adapter=none'),
          'the second tap stays unresolved')
    check(H.logged?('sequence=first', 'adapter=selectable', 'consumed=true'),
          'the first tap is reported with its adapter')
  end

  def self.define_message_probe
    Object.send(:define_method, :pbMessageDisplay) do |window, text|
      $harness_message_answer = Input.trigger?(Input::C)
    end
    Object.send(:private, :pbMessageDisplay)
  end

  # CP-23 / R27: an unreadable row rejects the whole batch.
  def self.scenario_touch_rejected_batch
    H.define_mkxp('pokemon_z')
    $PokemonSystem = nil
    H.define_input
    H.define_essentials_window
    H.load_layer
    window = SpriteWindow_Selectable.new
    broken = Object.new
    def broken.length
      7
    end

    def broken.[](index)
      raise 'unreadable row'
    end
    H.frame(H.touch_rows('good', 145, 105) + [broken])
    window.update
    check(window.index == 0, 'no window may act on a rejected batch')
    check(!Input.trigger?(c_button), 'a rejected batch grants nothing')
    check(H.logged?('batch rejected', 'RuntimeError'),
          'rejection must be logged with the error class')
  end

  # CP-24 / R28: idle frames never inspect windows nor enumerate objects.
  def self.scenario_touch_idle_cost
    H.define_mkxp('pokemon_z')
    $PokemonSystem = nil
    H.define_input
    H.define_essentials_window
    counting = Class.new(SpriteWindow_Selectable) do
      attr_reader :reads

      def visible
        @reads = (@reads || 0) + 1
        true
      end

      def active
        @reads = (@reads || 0) + 1
        true
      end

      def disposed?
        @reads = (@reads || 0) + 1
        false
      end
    end
    Object.const_set(:HarnessCountingWindow, counting)
    H.load_layer
    windows = Array.new(10) { HarnessCountingWindow.new }
    walks = [0]
    meta = class << ObjectSpace; self; end
    meta.send(:alias_method, :harness_each_object, :each_object)
    meta.send(:define_method, :each_object) do |*arguments, &block|
      walks[0] += 1
      harness_each_object(*arguments, &block)
    end
    H.trace = false
    frames = (ENV['INPUT_LAYER_IDLE_FRAMES'] || '100000').to_i
    frames.times do
      Input.update
      windows.each { |window| window.update }
    end
    reads = windows.inject(0) { |sum, window| sum + (window.reads || 0) }
    check(reads == 0, 'idle frames read window state ' + reads.to_s + ' times')
    check(walks[0] == 0, 'idle frames enumerated objects')
    check(windows.all? { |window| window.updates == frames },
          'every original update must run')
  end

  #--- windows ------------------------------------------------------------------------

  # CP-30 / CP-38 (fixture A) and R37 cursor sound.
  def self.scenario_essentials_window_hits
    H.define_mkxp('pokemon_z')
    $PokemonSystem = nil
    H.define_input
    H.define_essentials_window
    Object.send(:define_method, :pbPlayCursorSE) do
      $harness_cursor_sounds = ($harness_cursor_sounds || 0) + 1
    end
    Object.send(:private, :pbPlayCursorSE)
    H.load_layer
    window = SpriteWindow_Selectable.new
    window.viewport = H.viewport(20, 30, 5, 7)
    H.tap('a1', 145, 160)
    check(window.update == :base_result, 'original result preserved')
    check(window.index == 2, 'fixture A tap (145,160) selects entry 2')
    check(Input.trigger?(c_button) && !Input.trigger?(c_button),
          'fixture A confirms once')
    check($harness_cursor_sounds == 1, 'changing the index plays the cursor sound')

    window.index = -1
    H.tap('a2', 145, 128)
    window.update
    check(window.index == 1 && Input.trigger?(c_button),
          'a window without selection selects and confirms')

    window.viewport = H.viewport(0, 0)
    window.index = 0
    H.tap('a3', 145, 105)
    window.update
    check(window.index == 1 && Input.trigger?(c_button), 'plain viewport hit')

    window.index = 0
    H.frame(H.touch_rows('drag', 210, 170, 145, 96, true))
    window.update
    check(window.index == 0 && !Input.trigger?(c_button), 'a drag never confirms')

    H.frame([[0, 145, 105, 145, 105, 'x', false], [3, 145, 105, 145, 105, 'x', false]])
    window.update
    check(window.index == 0 && !Input.trigger?(c_button), 'a cancel never confirms')

    H.frame(H.touch_rows('split', 145, 140, 145, 105))
    window.update
    check(window.index == 0 && !Input.trigger?(c_button),
          'start and end on different entries must not act')
  end

  # CP-38 / CP-39 (fixtures B and C) and the VX item_rect family.
  def self.scenario_classic_and_vx_layouts
    H.define_mkxp('pokemon_z')
    $PokemonSystem = nil
    H.define_input
    H.define_classic_window
    H.load_layer
    window = Window_Selectable.new
    H.tap('b1', 200, 80)
    check(window.update == :classic_result, 'classic result preserved')
    check(window.index == 3 && Input.trigger?(c_button),
          'fixture B tap (200,80) selects entry 3')
    window.active = false

    unselected = Window_Selectable.new
    unselected.oy = 0
    unselected.index = -1
    H.tap('b2', 200, 80)
    unselected.update
    check(unselected.index == 1 && Input.trigger?(c_button),
          'fixture B without selection selects entry 1')
    unselected.active = false

    clipped = Window_Selectable.new
    clipped.height = 60
    clipped.oy = 0
    clipped.index = 0
    H.tap('c1', 80, 110)
    clipped.update
    check(clipped.index == 0 && !Input.trigger?(c_button),
          'fixture C: a tap outside the contents must not act')
    clipped.active = false

    [[:@column_max, 0], [:@item_max, 0]].each do |name, value|
      broken = Window_Selectable.new
      broken.oy = 0
      broken.index = -1
      broken.instance_variable_set(name, value)
      H.tap('zero' + name.to_s, 200, 80)
      broken.update
      check(!Input.trigger?(c_button), name.to_s + ' = 0 must not be touchable')
      broken.active = false
    end

    # A list that draws its cursor somewhere else is not a stock layout.
    drifting = Class.new(Window_Selectable) do
      def update
        :drifting_result
      end
    end
    Object.const_set(:HarnessDriftingWindow, drifting)
    Fgp2InputLayer.register_selectable_class(HarnessDriftingWindow)
    moved = HarnessDriftingWindow.new
    moved.oy = 0
    moved.index = 0
    moved.instance_variable_set(:@cursor_rect, Rect.new(3, 0, 88, 32))
    H.tap('cursor', 200, 80)
    check(moved.update == :drifting_result, 'late subclass result preserved')
    check(moved.index == 0 && !Input.trigger?(c_button),
          'a cursor off the stock layout must not be guessed')
    moved.instance_variable_set(:@cursor_rect, Rect.new(0, 0, 88, 32))
    H.tap('cursor-ok', 200, 80)
    moved.update
    check(moved.index == 1 && Input.trigger?(c_button),
          'the stock cursor position enables the layout')
    moved.active = false

    vx = Class.new do
      attr_accessor :x, :y, :width, :height, :index, :active, :visible, :ox, :oy,
                    :viewport, :openness

      def initialize
        @x = 0
        @y = 0
        @width = 200
        @height = 120
        @index = 0
        @active = true
        @visible = true
        @ox = 0
        @oy = 24
        @openness = 255
      end

      def standard_padding
        12
      end

      def item_max
        6
      end

      def item_rect(index)
        Rect.new(0, index * 24, 176, 24)
      end

      def update
        :vx_result
      end
    end
    Object.const_set(:HarnessVxWindow, vx)
    check(Fgp2InputLayer.register_selectable_class(HarnessVxWindow),
          'late registration must accept the class')
    list = HarnessVxWindow.new
    # contents origin (12,12); scrolled 24 up: entry 2 spans y 36..60.
    H.tap('vx', 50, 40)
    check(list.update == :vx_result, 'VX result preserved')
    check(list.index == 2 && Input.trigger?(c_button), 'VX item_rect hit')
    list.openness = 0
    H.tap('vx-closed', 50, 40)
    list.update
    check(!Input.trigger?(c_button), 'a closed window must not act')
  end

  # CP-42 / CP-43 / R38-R40: message scopes.
  def self.scenario_message_scopes
    H.define_mkxp('pokemon_z')
    $PokemonSystem = nil
    H.define_input
    H.define_essentials_window
    H.define_rgss_types
    Object.send(:define_method, :pbMessageDisplay) do |window, text|
      background = $harness_background
      background.update if background
      $harness_private_answer = Input.trigger?(Input::C)
      $harness_private_again = Input.trigger?(Input::C)
    end
    Object.send(:private, :pbMessageDisplay)
    Object.send(:define_method, :pbMessageWaitForInput) do |window, frames, pause|
      raise 'failure inside a message' if pause == :raise
      $harness_wait_answer = Input.trigger?(Input::C)
    end
    Object.send(:private, :pbMessageWaitForInput)
    kernel_meta = class << Kernel; self; end
    kernel_meta.send(:define_method, :pbMessageDisplay) do |window, text|
      $harness_kernel_answer = Input.trigger?(Input::C)
    end
    H.load_layer
    check(Object.private_method_defined?(:pbMessageDisplay),
          'the top-level message method must stay private')
    check(Kernel.respond_to?(:pbMessageDisplay),
          'the Kernel message method must stay public')
    message = HarnessSprite.new(0, 288, 512, 96)

    H.tap('m1', 80, 330)
    pbMessageDisplay(message, 'hello')
    check($harness_private_answer == true && $harness_private_again == false,
          'a tap inside the message confirms once')
    H.tap('m2', 80, 330)
    Kernel.pbMessageDisplay(message, 'hello')
    check($harness_kernel_answer == true, 'Kernel.pbMessageDisplay scope')
    H.tap('m3', 80, 330)
    pbMessageWaitForInput(message, 10, false)
    check($harness_wait_answer == true, 'pbMessageWaitForInput scope')
    H.tap('m4', 80, 100)
    pbMessageWaitForInput(message, 10, false)
    check($harness_wait_answer == false, 'a tap outside the message is ignored')

    background = SpriteWindow_Selectable.new
    background.viewport = H.viewport(0, 0)
    $harness_background = background
    H.tap('m5', 145, 105)
    pbMessageDisplay(message, 'blocking')
    check(background.index == 0, 'an open message blocks list windows')
    check($harness_private_answer == false, 'a background tap does not confirm')
    $harness_background = nil
    H.frame([])
    check(!Input.trigger?(c_button), 'nothing carries to the next frame')

    raised = H.raises? { pbMessageWaitForInput(message, 1, :raise) }
    check(raised, 'the original exception must propagate')
    H.tap('m6', 145, 105)
    background.update
    check(background.index == 1 && Input.trigger?(c_button),
          'the modal scope must be closed after an exception')
  end

  #--- Pokemon Realidea installation gates (CP-50) ----------------------------------

  def self.realidea_menu_confirms?(menu, arguments)
    H.tap('menu-gate', 350, 130)
    menu.update(*arguments)
    Input.trigger?(c_button)
  end

  def self.scenario_realidea_gate_wrong_marker
    H.realidea_launch
    H.define_input
    H.define_realidea_markers(:RPGMR_REALIDEA_PSCREEN_BAG_SHA256_V1)
    H.define_realidea_scenes
    H.load_layer
    bag = PokemonBag_Scene.new
    H.tap('bag-gate', 170, 88)
    bag.update
    check(!Input.trigger?(Input::RIGHT), 'a wrong marker must keep the bag adapter out')
    check(realidea_menu_confirms?(PokemonMenu_Scene.new, []),
          'the other adapters still install')
    check(H.logged?('realidea touch adapters installed: load_panel,modular_menu,game_mouse'),
          'the partial installation must be logged: ' + H.logs.inspect)
  end

  def self.scenario_realidea_gate_wrong_shape
    H.realidea_launch
    H.define_input
    H.define_realidea_markers
    H.define_realidea_scenes(1)
    H.load_layer
    check(!realidea_menu_confirms?(PokemonMenu_Scene.new, [:extra]),
          'a changed method shape must keep the menu adapter out')
    check(H.logged?('realidea touch adapters installed: load_panel,bag_pocket,game_mouse'),
          'the partial installation must be logged: ' + H.logs.inspect)
  end

  def self.scenario_realidea_gate_other_environment
    H.realidea_launch('pokemon_z')
    H.define_input
    H.define_realidea_markers
    H.define_realidea_scenes
    $mouse = Game_Mouse.new
    H.load_layer
    check(!realidea_menu_confirms?(PokemonMenu_Scene.new, []),
          'without the environment confirmation nothing installs')
    $mouse.result = true
    check($mouse.click?(Object.new), 'the mouse stays untouched')
    check(H.logged?('realidea touch adapters installed: none'),
          'the refusal must be logged: ' + H.logs.inspect)
  end

  #--- text entry ---------------------------------------------------------------------

  def self.define_text_window
    helper = Class.new do
      attr_accessor :cursor

      def initialize(cursor)
        @cursor = cursor
      end
    end
    Object.const_set(:HarnessCursor, helper)
    window = Class.new do
      attr_accessor :active, :deletes, :updates, :received

      def initialize(cursor)
        @helper = HarnessCursor.new(cursor)
        @active = true
        @deletes = 0
        @updates = 0
      end

      def delete
        @deletes += 1
        @helper.cursor -= 1
      end

      def update(*arguments)
        @updates += 1
        @received = arguments
        :typed
      end
    end
    Object.const_set(:Window_TextEntry_Keyboard, window)
  end

  # CP-60 / CP-61 / CP-62 / R46, plus the decisions on C6 and C7.
  def self.scenario_text_entry_backspace
    H.define_mkxp('pokemon_africanvs')
    H.keyboard_flag = true
    $PokemonSystem = nil
    H.define_input
    define_text_window
    Object.const_set(:USEKEYBOARDTEXTENTRY, true)
    H.load_layer
    window = Window_TextEntry_Keyboard.new(3)
    H.answers[:engine_triggerex?] = { :BACKSPACE => true }
    check(window.update.nil? && window.deletes == 1 && window.updates == 0,
          'Backspace must delete once and skip the original update')

    H.answers[:engine_triggerex?] = {}
    check(window.update(4, 5) == :typed && window.received == [4, 5],
          'without Backspace the original runs with its arguments')

    empty = Window_TextEntry_Keyboard.new(0)
    H.answers[:engine_triggerex?] = { :BACKSPACE => true }
    check(empty.update == :typed && empty.deletes == 0,
          'an empty field runs the original')

    idle = Window_TextEntry_Keyboard.new(2)
    idle.active = false
    check(idle.update == :typed && idle.deletes == 0, 'inactive windows never erase')

    class << Input
      def triggerex?(key)
        raise 'broken key query'
      end
    end
    check(window.update == :typed && window.deletes == 1,
          'a failing key query counts as not pressed')

    check(USEKEYBOARDTEXTENTRY == true,
          'keyboard constants are not touched (C6 is not part of FGplay 2)')
    marker = File.join(H.managed_dir, '.pokemon_essentials_detected')
    check(!File.exist?(marker), 'no Essentials marker is written (C7 retired)')
  end

  #--- Pokemon Anil -------------------------------------------------------------------

  def self.define_process_stubs
    class << IO
      def popen(*arguments, &block)
        InputLayerHarness.note(:popen, arguments[0])
        block ? block.call(:stub_stream) : :stub_stream
      end
    end
    Kernel.send(:define_method, :system) do |*arguments|
      InputLayerHarness.note(:system, arguments[0])
      :delegated
    end
    Kernel.send(:private, :system)
    class << Kernel
      def system(*arguments)
        InputLayerHarness.note(:kernel_system, arguments[0])
        :delegated
      end

      def msgbox(text)
        InputLayerHarness.note(:msgbox, text)
        nil
      end
    end
  end

  # CP-71 / CP-72 / CP-73 / R50.
  def self.scenario_anil_updater_bridge
    H.define_mkxp('pokemon_anil')
    $PokemonSystem = nil
    H.define_input
    define_process_stubs
    H.load_layer
    path = './poke_updater/poke_updater.exe'
    stream = IO.popen(path)
    check(stream.is_a?(IO) && stream.read == '', 'popen must return an empty stream')
    stream.close
    check(H.counts[:popen] == 0, 'no process may be started')
    telemetry = H.logs.select do |line|
      line == 'RGSS Ruby telemetry: host_update_request game=pokemon_anil platform=ios'
    end
    check(telemetry.length == 1, 'one telemetry line per request')
    notes = H.calls_named(:msgbox)
    check(notes.length == 1, 'one blocking notice per request')
    text = notes[0][1].to_s
    ['Windows', 'iPhone', 'iPad', 'Importar', 'partidas', 'ajustes'].each do |word|
      check(text.include?(word), 'the notice must mention ' + word)
    end

    seen = nil
    check(IO.popen(path) { |io| seen = io; 42 } == 42, 'popen block value')
    check(seen.closed?, 'the stream is closed after the block')
    failed = nil
    check(H.raises? { IO.popen(path) { |io| failed = io; raise 'block failure' } },
          'a failing block still raises')
    check(failed.closed?, 'the stream is closed after a failing block')
    check(system(path) == true && Kernel.system(path) == true,
          'system answers true for the updater')
    check(Kernel.private_method_defined?(:system), 'Kernel#system stays private')
    check(H.counts[:system] == 0 && H.counts[:kernel_system] == 0,
          'system must not run the updater')
    check(H.calls_named(:msgbox).length == 5, 'every request shows the notice')

    accepted = [path, '.\\poke_updater\\poke_updater.exe',
                '"./poke_updater/poke_updater.exe"',
                '/ruta/al/juego/poke_updater/poke_updater.exe',
                '"/ruta con espacios/poke_updater/poke_updater.exe"',
                "'/otra ruta/poke_updater/poke_updater.exe'",
                '  ./POKE_UPDATER/Poke_Updater.EXE  ']
    accepted.each do |command|
      check(system(command) == true, 'must be recognised: ' + command)
    end
    check(H.counts[:system] == 0, 'recognised commands never delegate')
    rejected = ['./poke_updater/poke_updater.exe; rm x',
                '/a/poke_updater/poke_updater.exe && x',
                '/a b/poke_updater/poke_updater.exe',
                './poke_updater/poke_updater.exe --opcion',
                'echo $(x)/poke_updater/poke_updater.exe',
                'c:/juego/poke_updater/poke_updater.exe',
                '/a|b/poke_updater/poke_updater.exe',
                '/a*/poke_updater/poke_updater.exe',
                '/a`b`/poke_updater/poke_updater.exe',
                '"/a"b"/poke_updater/poke_updater.exe"',
                '/a{b}/poke_updater/poke_updater.exe', 'notepad.exe']
    rejected.each do |command|
      before = H.counts[:system]
      check(system(command) == :delegated && H.counts[:system] == before + 1,
            'must be delegated: ' + command)
    end
    check(Kernel.system('ls') == :delegated, 'Kernel.system delegates')
    check(IO.popen('ls') == :stub_stream, 'popen delegates other commands')
    check(IO.popen(['./poke_updater/poke_updater.exe', 'x']) == :stub_stream,
          'an argument list is not the updater')
  end

  # CP-74: other profiles keep popen and system.
  def self.scenario_other_profile_keeps_processes
    H.define_mkxp('pokemon_z')
    $PokemonSystem = nil
    H.define_input
    define_process_stubs
    graphics = Module.new
    Object.const_set(:Graphics, graphics)
    class << graphics
      attr_accessor :frame_rate
    end
    graphics.frame_rate = 40
    H.load_layer
    check(IO.popen('./poke_updater/poke_updater.exe') == :stub_stream,
          'popen must not be intercepted')
    check(system('./poke_updater/poke_updater.exe') == :delegated,
          'system must not be intercepted')
    check(Graphics.frame_rate == 40, 'the clock belongs to Anil only')
  end

  def self.define_movement_fixtures
    global = Class.new do
      attr_accessor :bicycle, :surfing, :diving, :descending_waterfall,
                    :ascending_waterfall, :rockclimb, :lavasurfing,
                    :descending_lavafall, :ascending_lavafall,
                    :crossing_whirlpool, :crossing_lavaswirl, :lifting
    end
    Object.const_set(:HarnessGlobal, global)
    character = Class.new do
      attr_reader :move_speed

      def initialize
        @move_speed = 3.5
        @move_time = 2.0 / (2**@move_speed)
        @move_route_forcing = false
      end

      def move_speed=(value)
        @move_speed = value
        @move_time = if value == 6
                       0.05
                     elsif value == 5
                       0.1
                     else
                       2.0 / (2**value)
                     end
      end
    end
    Object.const_set(:Game_Character, character)
    player = Class.new(Game_Character) do
      def set_movement_type(type)
        self.move_speed = type == :running ? 5.5 : 3.5
        :base_movement
      end
    end
    Object.const_set(:Game_Player, player)
  end

  def self.speed_of(player)
    [player.instance_variable_get(:@move_speed),
     player.instance_variable_get(:@move_time)]
  end

  # CP-70 / CP-75..CP-79 / R49 / R51, plus CP-03 for the Anil hooks.
  def self.scenario_anil_clock_and_running_pace
    H.define_mkxp('pokemon_anil')
    $PokemonSystem = nil
    H.define_input
    graphics = Module.new
    Object.const_set(:Graphics, graphics)
    class << graphics
      attr_accessor :frame_rate
    end
    graphics.frame_rate = 40
    define_movement_fixtures
    $PokemonGlobal = HarnessGlobal.new
    $game_player = Game_Player.new
    H.load_layer
    check(Graphics.frame_rate == 60, 'Anil runs its clock at 60 FPS')
    unless Game_Player.respond_to?(:prepend, true)
      # Ruby 1.8/1.9 cannot prepend; Anil itself only runs on Ruby 3.1.
      $game_player.set_movement_type(:running)
      check(speed_of($game_player)[0] == 5.5, 'older Ruby leaves the game alone')
      return
    end
    H.load_layer
    check(Game_Player.ancestors.count { |a| a.equal?(Fgp2InputLayer::Anil::RunPace) } == 1,
          'the pace hook must be prepended once')

    result = $game_player.set_movement_type(:running)
    check(result == :base_movement, 'the game result must be kept')
    check(speed_of($game_player) == [4.0, 0.125], 'running pace on foot')

    $game_player.set_movement_type(:walking)
    walking = speed_of($game_player)
    check(walking[0] == 3.5 && (walking[1] - 2.0 / (2**3.5)).abs < 0.000001,
          'walking is untouched')

    $game_player.set_movement_type('running')
    check(speed_of($game_player) == [4.0, 0.125], 'string types count too')

    Fgp2InputLayer::Anil.vehicle_flags.each do |flag|
      $PokemonGlobal.__send__((flag.to_s + '=').to_sym, true)
      $game_player.set_movement_type(:running)
      check(speed_of($game_player)[0] == 5.5, flag.to_s + ' keeps the game speed')
      $PokemonGlobal.__send__((flag.to_s + '=').to_sym, false)
    end

    $game_player.instance_variable_set(:@move_route_forcing, true)
    $game_player.set_movement_type(:running)
    check(speed_of($game_player)[0] == 5.5, 'forced routes keep the game speed')
    $game_player.instance_variable_set(:@move_route_forcing, false)

    other = Game_Player.new
    other.set_movement_type(:running)
    check(speed_of(other)[0] == 5.5, 'only $game_player is paced')

    $PokemonGlobal = nil
    $game_player.set_movement_type(:running)
    check(speed_of($game_player) == [4.0, 0.125], 'no global state means on foot')

    # A plugin redefines the method after the postload (CP-76).
    Game_Player.send(:define_method, :set_movement_type) do |type|
      self.move_speed = type == :running ? 5.5 : 3.5
      :plugin_movement
    end
    H.load_layer
    check(Game_Player.ancestors.count { |a| a.equal?(Fgp2InputLayer::Anil::RunPace) } == 1,
          'reinstalling must not stack the hook')
    check($game_player.set_movement_type(:running) == :plugin_movement,
          'the plugin result must be kept')
    check(speed_of($game_player) == [4.0, 0.125], 'the plugin speed is paced too')

    installs = H.logs.select { |line| line.include?('anil running pace hooked') }
    firsts = H.logs.select { |line| line.include?('anil running pace applied') }
    check(installs.length == 1, 'installation logged once: ' + installs.inspect)
    check(firsts.length == 1, 'first adjustment logged once: ' + firsts.inspect)
  end
end

#--- driver ---------------------------------------------------------------------------

scenario_names = InputLayerScenarios.methods.map { |name| name.to_s }.select do |name|
  name.index('scenario_') == 0
end.map { |name| name.sub('scenario_', '') }.sort

command = ARGV[0]
if command == 'list'
  scenario_names.each { |name| puts name }
elsif command.nil? || command == 'all'
  ruby = ENV['INPUT_LAYER_RUBY'] || 'ruby'
  failed = scenario_names.reject do |name|
    arguments = [ruby, __FILE__, name]
    arguments << ARGV[1] if ARGV[1]
    system(*arguments)
  end
  if failed.empty?
    puts 'PASS all ' + scenario_names.length.to_s + ' input layer scenarios'
  else
    puts 'FAIL ' + failed.join(', ')
    exit(1)
  end
else
  unless scenario_names.include?(command)
    puts 'FAIL unknown scenario ' + command
    exit(2)
  end
  InputLayerHarness.postload = ARGV[1] if ARGV[1]
  InputLayerScenarios.__send__(('scenario_' + command).to_sym)
  InputLayerHarness.pass(command)
end
