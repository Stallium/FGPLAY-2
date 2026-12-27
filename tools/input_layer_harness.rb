# input_layer_harness.rb
#
# Simulated engine for the behaviour tests of scripts/postload/pokemon_input.rb
# (the FGplay 2 input layer). No RGSS runtime, game, save or device is used:
# the harness builds the engine's Input module (engine_* functions plus the
# stock names bound to the same code, as binding/input-binding.cpp does), the
# MKXP helpers, a managed directory and small RGSS-like fixtures, then loads
# the real postload file.
#
# It must run on the engine's Ruby 1.8.7 and 3.1 validators and on host Ruby:
# no keyword arguments, no stdlib requires, no Ruby 1.9+ only methods.

module InputLayerHarness
  TOOLS = File.expand_path(File.dirname(__FILE__))

  class << self
    attr_accessor :rows, :answers, :calls, :counts, :logs, :managed_dir,
                  :keyboard_flag, :trace, :win32_calls, :skip_update,
                  :fast_forward
    attr_writer :postload
  end

  @rows = []
  @answers = {}
  @calls = []
  @counts = Hash.new(0)
  @logs = []
  @checks = 0
  @trace = true
  @win32_calls = 0

  def self.postload
    @postload || File.join(TOOLS, '..', 'scripts', 'postload', 'pokemon_input.rb')
  end

  #--- assertions ---------------------------------------------------------------

  def self.check(condition, message)
    unless condition
      $stderr.puts('FAIL: ' + message)
      $stdout.puts('FAIL: ' + message)
      $stdout.flush
      exit(1)
    end
    @checks += 1
  end

  def self.checks
    @checks
  end

  def self.pass(label)
    $stdout.puts('PASS ' + label + ' (' + @checks.to_s + ' checks, Ruby ' +
                 RUBY_VERSION + ')')
  end

  # Runs the block and reports whether it raised.
  def self.raises?
    yield
    false
  rescue StandardError
    true
  end

  #--- scratch files ------------------------------------------------------------

  # A new folder that only this process uses. An existing path is never
  # reused, so cleanup can only ever remove what the harness created.
  def self.scratch_dir
    base = ENV['TMPDIR'] || '/tmp'
    path = nil
    loop do
      @serial = (@serial || 0) + 1
      path = File.join(base, 'fgp2-input-layer-' + Process.pid.to_s + '-' +
                       @serial.to_s)
      break unless File.exist?(path) || File.symlink?(path)
    end
    Dir.mkdir(path)
    (@scratch ||= []) << path
    path
  end

  def self.write_file(path, text)
    File.open(path, 'wb') { |file| file.write(text) }
    (@written ||= []) << path
  end

  # Removes only the files the harness wrote and the folders it created.
  def self.cleanup
    (@written || []).each { |path| File.delete(path) if File.file?(path) }
    (@scratch || []).each { |dir| Dir.rmdir(dir) rescue nil }
  end

  at_exit { InputLayerHarness.cleanup }

  #--- engine doubles -------------------------------------------------------------

  # MKXP helpers as mkxp_wrap.rb defines them. +profile_text+ nil leaves the
  # managed directory without a profile file.
  def self.define_mkxp(profile_text)
    dir = scratch_dir
    if profile_text
      write_file(File.join(dir, '.certified-profile'), profile_text)
    end
    @managed_dir = dir
    mkxp = Module.new
    Object.const_set(:MKXP, mkxp)
    class << mkxp
      def managed_config_dir
        InputLayerHarness.managed_dir
      end

      def use_in_game_keyboard?
        InputLayerHarness.keyboard_flag ? true : false
      end

      def puts(line)
        InputLayerHarness.logs << line.to_s
      end
    end
    dir
  end

  # Only System.puts, for launches without the MKXP helpers.
  def self.define_system_log
    system_module = Module.new
    Object.const_set(:System, system_module)
    class << system_module
      def puts(line)
        InputLayerHarness.logs << line.to_s
      end
    end
  end

  def self.button_values
    [[:DOWN, 2], [:LEFT, 4], [:RIGHT, 6], [:UP, 8], [:A, 11], [:B, 12],
     [:C, 13], [:X, 14], [:Y, 15], [:Z, 16], [:L, 17], [:R, 18],
     [:SHIFT, 21], [:CTRL, 22], [:ALT, 23], [:F5, 25], [:F6, 26], [:F7, 27],
     [:F8, 28], [:F9, 29], [:MOUSELEFT, 38], [:HOME, 43]]
  end

  # Engine Input module. Stock names are aliases of the engine functions,
  # exactly like the native binding registers both names for one function.
  def self.define_input(rgss3 = false)
    input = Module.new
    Object.const_set(:Input, input)
    button_values.each do |name, value|
      input.const_set(name, rgss3 ? name : value)
    end
    class << input
      def engine_update
        InputLayerHarness.skip_update = false
        InputLayerHarness.note(:engine_update, nil)
        nil
      end

      def engine_skip_next_update(skip)
        previous = InputLayerHarness.skip_update ? true : false
        InputLayerHarness.skip_update = skip
        previous
      end

      def engine_fast_forward?
        InputLayerHarness.fast_forward ? true : false
      end

      # The stock name honours a skipped update, like the native one.
      def update
        return engine_update unless InputLayerHarness.skip_update
        InputLayerHarness.skip_update = false
        nil
      end

      def engine_press?(key)
        InputLayerHarness.answer(:engine_press?, key, false)
      end

      def engine_trigger?(key)
        InputLayerHarness.answer(:engine_trigger?, key, false)
      end

      def engine_repeat?(key)
        InputLayerHarness.answer(:engine_repeat?, key, false)
      end

      def engine_pressex?(key)
        InputLayerHarness.answer(:engine_pressex?, key, false)
      end

      def engine_triggerex?(key)
        InputLayerHarness.answer(:engine_triggerex?, key, false)
      end

      def engine_repeatex?(key)
        InputLayerHarness.answer(:engine_repeatex?, key, false)
      end

      def engine_releaseex?(key)
        InputLayerHarness.answer(:engine_releaseex?, key, false)
      end

      def engine_repeatcount(key)
        InputLayerHarness.answer(:engine_repeatcount, key, 0)
      end

      def engine_dir4
        InputLayerHarness.answer(:engine_dir4, nil, 0)
      end

      def engine_dir8
        InputLayerHarness.answer(:engine_dir8, nil, 0)
      end

      def engine_pointer_events
        InputLayerHarness.pointer_rows
      end

      alias_method :press?, :engine_press?
      alias_method :trigger?, :engine_trigger?
      alias_method :repeat?, :engine_repeat?
      alias_method :pressex?, :engine_pressex?
      alias_method :triggerex?, :engine_triggerex?
      alias_method :repeatex?, :engine_repeatex?
      alias_method :releaseex?, :engine_releaseex?
      alias_method :repeatcount, :engine_repeatcount
      alias_method :dir4, :engine_dir4
      alias_method :dir8, :engine_dir8
    end
    input
  end

  # Removes an engine function (an older or broken engine build).
  def self.drop_engine_function(name)
    (class << Input; self; end).send(:remove_method, name)
  end

  def self.note(name, key)
    @counts[name] += 1
    @calls << [name, key] if @trace
  end

  def self.answer(name, key, fallback)
    note(name, key)
    table = @answers[name]
    return fallback if table.nil?
    return table unless table.is_a?(Hash)
    table.key?(key) ? table[key] : fallback
  end

  # A fresh copy of the current batch on every read, like the native.
  def self.pointer_rows
    note(:engine_pointer_events, nil)
    @rows.map { |row| row.is_a?(Array) ? row.dup : row }
  end

  def self.calls_named(name)
    @calls.select { |call| call[0] == name }
  end

  # Win32API stand-in that only counts calls (the layer must never call it).
  def self.define_win32api
    klass = Class.new do
      def initialize(*arguments); end

      def call(*arguments)
        InputLayerHarness.win32_calls += 1
        0
      end
    end
    Object.const_set(:Win32API, klass)
  end

  #--- touch helpers --------------------------------------------------------------

  # Rows of one finished touch: began at the start point, ended at (x, y).
  def self.touch_rows(sequence, x, y, start_x = nil, start_y = nil,
                      dragged = false)
    start_x ||= x
    start_y ||= y
    [[0, start_x, start_y, start_x, start_y, sequence, false],
     [2, x, y, start_x, start_y, sequence, dragged]]
  end

  # One input frame: the engine publishes +rows+ and the game calls
  # Input.update.
  def self.frame(rows = [])
    @rows = rows
    Input.update
  end

  def self.tap(sequence, x, y)
    frame(touch_rows(sequence, x, y))
  end

  def self.logged?(*fragments)
    @logs.any? { |line| fragments.all? { |piece| line.include?(piece) } }
  end

  def self.load_layer
    load postload
    define_frame_rate
  end

  # Graphics.frame_rate, on whatever Graphics the scenario has.
  def self.define_frame_rate
    Object.const_set(:Graphics, Module.new) unless Object.const_defined?(:Graphics)
    class << Graphics
      attr_accessor :own_turbo

      def engine_own_turbo(on)
        self.own_turbo = on
      end
    end
    return if Graphics.respond_to?(:frame_rate)
    class << Graphics
      attr_accessor :frame_rate
    end
    Graphics.frame_rate = 40
  end

  #--- RGSS-like fixtures ---------------------------------------------------------

  def self.define_rgss_types
    unless Object.const_defined?(:Rect)
      rect = Class.new do
        attr_accessor :x, :y, :width, :height

        def initialize(x = 0, y = 0, width = 0, height = 0)
          @x = x
          @y = y
          @width = width
          @height = height
        end

        def set(x, y, width, height)
          @x = x
          @y = y
          @width = width
          @height = height
        end
      end
      Object.const_set(:Rect, rect)
    end
    unless Object.const_defined?(:HarnessViewport)
      viewport = Class.new do
        attr_accessor :rect, :ox, :oy, :z, :visible, :disposed

        def initialize(x = 0, y = 0, width = 512, height = 384)
          @rect = Rect.new(x, y, width, height)
          @ox = 0
          @oy = 0
          @z = 0
          @visible = true
          @disposed = false
        end

        def disposed?
          @disposed
        end
      end
      Object.const_set(:HarnessViewport, viewport)
    end
    unless Object.const_defined?(:HarnessSprite)
      sprite = Class.new do
        attr_accessor :x, :y, :ox, :oy, :zoom_x, :zoom_y, :angle, :src_rect,
                      :visible, :viewport, :selected, :refreshes, :disposed

        def initialize(x, y, width, height, viewport = nil)
          @x = x
          @y = y
          @ox = 0
          @oy = 0
          @zoom_x = 1.0
          @zoom_y = 1.0
          @angle = 0
          @src_rect = Rect.new(0, 0, width, height)
          @visible = true
          @viewport = viewport
          @selected = false
          @refreshes = 0
          @disposed = false
        end

        def disposed?
          @disposed
        end

        def pbRefresh
          @refreshes += 1
        end
      end
      Object.const_set(:HarnessSprite, sprite)
    end
  end

  def self.viewport(x, y, ox = 0, oy = 0, width = 512, height = 384)
    port = HarnessViewport.new(x, y, width, height)
    port.ox = ox
    port.oy = oy
    port
  end

  # Essentials SpriteWindow_Selectable (fixture A of the specification):
  # window (100, 50) 232x128, borders 32, three 200x32 rows.
  def self.define_essentials_window
    define_rgss_types
    klass = Class.new do
      attr_accessor :x, :y, :width, :height, :viewport, :active, :visible,
                    :index, :z, :disposed, :updates, :items, :openness

      def initialize
        @x = 100
        @y = 50
        @width = 232
        @height = 128
        @viewport = HarnessViewport.new(0, 0, 512, 384)
        @active = true
        @visible = true
        @index = 0
        @z = 0
        @disposed = false
        @updates = 0
        @items = 3
        @openness = 255
      end

      def disposed?
        @disposed
      end

      def borderX
        32
      end

      def borderY
        32
      end

      def itemCount
        @items
      end

      def itemRect(index)
        Rect.new(0, index * 32, 200, 32)
      end

      def update(*arguments)
        @updates += 1
        block_given? ? yield(arguments) : :base_result
      end
    end
    Object.const_set(:SpriteWindow_Selectable, klass)
  end

  #--- Pokemon Realidea fixtures (fixture F of the specification) -------------------

  # Source markers the engine appends to the certified Realidea scripts.
  def self.realidea_markers
    [[:RPGMR_REALIDEA_PSCREEN_BAG_SHA256_V1,
      'a2082a90f6da87cc7f699bffdf3325c766407fa9ef940022b3f021432495fa31'],
     [:RPGMR_REALIDEA_PSCREEN_LOAD_SHA256_V1,
      'f5d007d053f85c76d04969dac3575589bb2bf9ccc17fad181efcb56a252da24d'],
     [:RPGMR_REALIDEA_MODULAR_MENU_SHA256_V1,
      'f66917088bfe7fab347a9306f46f5148e46d73585fc4176856e4b0aacc66a038'],
     [:RPGMR_REALIDEA_RATON_SHA256_V1,
      '7d75e2b7749780f5f933e3e71ca495073a37e310c898022c9421001c92f07383']]
  end

  # Defines the markers; +wrong+ names one marker that gets another value.
  def self.define_realidea_markers(wrong = nil)
    realidea_markers.each do |name, digest|
      Object.const_set(name, name == wrong ? digest.reverse : digest)
    end
  end

  # Realidea profile, environment confirmation and Essentials state.
  def self.realidea_launch(environment = 'pokemon_realidea')
    define_mkxp('pokemon_realidea')
    ENV['MKXPZ_CERTIFIED_RUNTIME_PROFILE'] = environment
    $PokemonSystem = Object.new
    memory = Object.new
    class << memory
      attr_accessor :menuLastChoice
    end
    $PokemonTemp = memory
  end

  # Load screen, modular pause menu, bag and Game_Mouse with the method
  # shapes of the certified scripts. +menu_update_arity+ 1 simulates a
  # modified menu script.
  def self.define_realidea_scenes(menu_update_arity = 0)
    define_rgss_types
    chooser = Class.new do
      attr_accessor :index, :active, :visible

      def initialize(index)
        @index = index
        @active = true
        @visible = false
      end
    end
    Object.const_set(:HarnessChooser, chooser)

    load_scene = Class.new do
      attr_reader :sprites

      def initialize
        @commands = ['Continuar', 'Opciones']
        @sprites = {
          'cmdwindow' => HarnessChooser.new(0),
          'panel0' => HarnessSprite.new(48, 32, 420, 222),
          'panel1' => HarnessSprite.new(48, 256, 420, 222)
        }
        @sprites['panel0'].selected = true
        @sprites['panel0'].instance_variable_set(:@isContinue, true)
        @sprites['panel1'].instance_variable_set(:@isContinue, false)
      end

      def pbUpdate
        :load_updated
      end

      def pbChoose(commands)
        0
      end
    end
    Object.const_set(:PokemonLoadScene, load_scene)

    menu_scene = Class.new do
      attr_accessor :index, :entries, :sprites

      def initialize
        @index = 0
        @entries = [:party, :bag, :save]
        @sprites = {
          '0' => HarnessSprite.new(320, 50, 140, 52),
          '1' => HarnessSprite.new(320, 114, 140, 52),
          '2' => HarnessSprite.new(320, 178, 140, 52)
        }
      end

      def pbStartScene; end
    end
    if menu_update_arity == 0
      # "||" keeps the arity at 0 on Ruby 1.8 as well.
      menu_scene.send(:define_method, :update) { || :menu_updated }
    else
      menu_scene.send(:define_method, :update) { |extra| :menu_updated }
    end
    Object.const_set(:PokemonMenu_Scene, menu_scene)

    bag_scene = Class.new do
      attr_reader :sprites

      def initialize
        list = HarnessChooser.new(0)
        list.visible = true
        @sprites = {
          'itemwindow' => list,
          'leftarrow' => HarnessSprite.new(-4, 76, 40, 28),
          'rightarrow' => HarnessSprite.new(150, 76, 40, 28)
        }
      end

      def update
        :bag_updated
      end

      def pbChooseItem(lockpocket = false)
        0
      end
    end
    Object.const_set(:PokemonBag_Scene, bag_scene)

    mouse = Class.new do
      attr_accessor :result, :x, :y, :over

      def initialize
        @result = false
        @x = 145
        @y = 128
        @over = true
      end

      def update; end

      def over?(object, width = nil, height = nil)
        @over
      end

      def click?(*arguments)
        @result
      end
    end
    Object.const_set(:Game_Mouse, mouse)
  end

  # Stock RGSS1 Window_Selectable (fixture B): window (10, 20) 240x120,
  # 4 items in 2 columns, scrolled down one row (oy = 32), index 2.
  def self.define_classic_window
    define_rgss_types
    klass = Class.new do
      attr_accessor :x, :y, :width, :height, :active, :visible, :viewport,
                    :ox, :oy, :z, :updates
      attr_reader :index, :cursor_rect

      def initialize
        @x = 10
        @y = 20
        @width = 240
        @height = 120
        @active = true
        @visible = true
        @viewport = HarnessViewport.new(50, 40, 512, 384)
        @viewport.ox = 10
        @viewport.oy = 5
        @ox = 0
        @oy = 32
        @z = 0
        @item_max = 4
        @column_max = 2
        @index = 2
        @updates = 0
        @cursor_rect = Rect.new(0, 0, 0, 0)
        update_cursor_rect
      end

      def disposed?
        false
      end

      def index=(value)
        @index = value
        update_cursor_rect
      end

      def item_max
        @item_max
      end

      def update_cursor_rect
        if @index < 0 || @column_max <= 0
          @cursor_rect = Rect.new(0, 0, 0, 0)
          return
        end
        cell = @width / @column_max - 32
        @cursor_rect = Rect.new((@index % @column_max) * (cell + 32),
                                (@index / @column_max) * 32 - @oy, cell, 32)
      end

      def update
        @updates += 1
        update_cursor_rect
        :classic_result
      end
    end
    Object.const_set(:Window_Selectable, klass)
  end
end
