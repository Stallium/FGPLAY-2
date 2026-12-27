# ShellsGame -- Main. Runs after the engine postload and prints one line per
# check:
#   SHELLS_CHECK ok <label>
#   SHELLS_CHECK FAIL <label> :: expected <x> got <y>
#   SHELLS_VALUE <name>=<value>
#   SHELLS_RESULT scenario=<name> checks=<n> failures=<m>
# Works on the real engine (RGSS1/2/3) and on the fake engine of
# ThirdParty/mkxp-z-apple-mobile/tools/test_rgss_plugin_stubs.rb.
# Ruby 1.8.7-compatible.

module ShellsReport
  @checks = 0
  @failures = 0

  def self.check(label, actual, expected)
    @checks += 1
    if actual == expected
      puts "SHELLS_CHECK ok #{label}"
    else
      @failures += 1
      puts "SHELLS_CHECK FAIL #{label} :: expected #{expected.inspect} got #{actual.inspect}"
    end
  end

  def self.check_true(label, value)
    check(label, value ? true : false, true)
  end

  def self.attempt
    [yield, nil]
  rescue StandardError, ScriptError => e
    [nil, e]
  end

  def self.no_error(label)
    result, error = attempt { yield }
    check(label, error ? "#{error.class}: #{error.message}" : nil, nil)
    result
  end

  def self.value(name, data)
    puts "SHELLS_VALUE #{name}=#{data.inspect}"
  end

  def self.finish(scenario)
    puts "SHELLS_RESULT scenario=#{scenario} checks=#{@checks} failures=#{@failures}"
  end
end

def shells_own_constant?(owner, name)
  RUBY_VERSION < '1.9' ? owner.const_defined?(name) : owner.const_defined?(name, false)
end

scenario = SHELLS_SCENARIO
report = ShellsReport
shapes_conflict = scenario == 'conflicting_shapes'

# B01 Game.msgbox
case scenario
when 'rgss3_full'
  forwarded = []
  kernel_singleton = class << Kernel; self; end
  kernel_singleton.send(:alias_method, :shells_real_msgbox, :msgbox) if Kernel.respond_to?(:msgbox)
  kernel_singleton.send(:define_method, :msgbox) { |*args| forwarded << args; :shown }
  report.check('Game.msgbox forwards to Kernel.msgbox', Game.msgbox('a', 'b'), :shown)
  report.check('Game.msgbox keeps the arguments', forwarded, [['a', 'b']])
  if kernel_singleton.method_defined?(:shells_real_msgbox)
    kernel_singleton.send(:alias_method, :msgbox, :shells_real_msgbox)
  end
when 'rgss3_wrapper'
  report.check("the game's own Game.msgbox stays", Game.msgbox('a'), :game_msgbox)
else
  report.check_true('Game is not created', !shells_own_constant?(Object, :Game))
end

# B02 Map_Saver
if shapes_conflict
  report.check_true('Map_Saver module left alone', Map_Saver.instance_of?(Module))
  report.check_true('Map_Saver block skipped as a whole', !shells_own_constant?(Object, :TH))
else
  report.check('Map_Saver.new', Map_Saver.new.class, Map_Saver)
  saver = Map_Saver.new(3, 4, 5)
  report.check('Map_Saver#set_scale', saver.set_scale(2), nil)
  report.check('Map_Saver#mapshot', saver.mapshot, nil)
  report.check('Map_Saver#screenshot', saver.screenshot, nil)
  mapshot = TH::Map_Saver::Mapshot_Button
  screenshot = TH::Map_Saver::Screenshot_Button
  report.check('Map_Saver buttons are equal', mapshot, screenshot)
  report.check_true('Map_Saver button above 65535 and within 32 bits',
                    mapshot.is_a?(Integer) && mapshot > 65_535 && mapshot < 4_294_967_296)
  report.check('Input.trigger? never sees it', Input.trigger?(mapshot), false)
  report.check('Input.press? never sees it', Input.press?(mapshot), false)
  report.check('Input.repeat? never sees it', Input.repeat?(mapshot), false)
end

# B03 Cache
if shapes_conflict
  report.check_true('Cache class left alone', Cache.instance_of?(Class) && !Cache.respond_to?(:bitmap_save_ss))
else
  first = Cache.bitmap_save_ss({}, 0)
  second = Cache.bitmap_save_ss({}, 0)
  report.check('bitmap_save_ss size', [first.width, first.height], [205, 150])
  report.check_true('bitmap_save_ss is a live, new bitmap each call', !first.disposed? && !first.equal?(second))
  picture = Cache.savefile_picture('a')
  report.check('savefile_picture size', [picture.width, picture.height], [160, 120])
  report.check_true('savefile_picture is new each call', !picture.equal?(Cache.savefile_picture('a')))
end

# B04 DataManager.make_thumbnail
case scenario
when 'rgss3_full'
  report.no_error('make_thumbnail runs without touching Save/') { DataManager.make_thumbnail }
  thumbnails = DataManager.instance_variable_get(:@thumbnails)
  current = DataManager.instance_variable_get(:@current_thumbnail)
  dummy = DataManager.instance_variable_get(:@dummy_thumbnail)
  report.check('make_thumbnail leaves an empty thumbnail table', thumbnails, {})
  report.check('make_thumbnail current thumbnail is 1x1', current && [current.width, current.height], [1, 1])
  report.check('make_thumbnail dummy thumbnail is 1x1', dummy && [dummy.width, dummy.height], [1, 1])
when 'rgss2_thumbnail'
  report.check('RGSS2 keeps the plugin make_thumbnail', DataManager.make_thumbnail, :original)
else
  report.check_true('DataManager is not created', !shells_own_constant?(Object, :DataManager))
end

# B05 Bitmap#exportBitmap
unwritable = '/fgplay-shells-no-such-dir/export.png'
small = Bitmap.new(8, 8)
report.check('exportBitmap(name, type)', report.no_error('exportBitmap does not raise') { small.exportBitmap(unwritable, 0) }, nil)
report.check('exportBitmap(name, type, background)',
             report.no_error('exportBitmap with a background does not raise') { small.exportBitmap(unwritable, 0, Color.new(0, 0, 0)) }, nil)

# B06 / TB6 / TB7 _draw_text and _text_size
canvas = Bitmap.new(100, 24)
report.check_true('Bitmap#_draw_text exists', canvas.respond_to?(:_draw_text))
report.check_true('Bitmap#_text_size exists', canvas.respond_to?(:_text_size))
case scenario
when 'rgss3_full'
  report.check("the game's own _draw_text stays", canvas._draw_text(0, 0, 100, 24, 'hola'), :game_marker)
when 'rgss3_wrapper'
  outcome, error = report.attempt { canvas.draw_text(0, 0, 100, 24, 'hola') }
  report.check('a draw_text wrapper calling _draw_text does not recurse',
               error ? error.class.name : outcome, :wrapped)
else
  report.no_error('_draw_text draws') { canvas._draw_text(0, 0, 100, 24, 'hola') }
end
size = report.no_error('_text_size measures') { canvas._text_size('hola') }
report.check_true('_text_size answers a rect', size.respond_to?(:width))

# B07 Wora_NSS (TB4)
report.check('Wora_NSS::SCREENSHOT_IMAGE', Wora_NSS::SCREENSHOT_IMAGE, false)
report.check('Wora_NSS::PREMADE_IMAGE', Wora_NSS::PREMADE_IMAGE, false)

# B08 TKTK_Bitmap
blender = Class.new { include TKTK_Bitmap }.new
report.check('blend_blt with 5 arguments', blender.blend_blt(1, 2, 3, 4, 5), nil)
report.check('blend_blt with 7 arguments', blender.blend_blt(1, 2, 3, 4, 5, 1, 128), nil)
report.check('TKTK_Bitmap.blend_blt', TKTK_Bitmap.blend_blt(1, 2, 3, 4, 5, 0), nil)

# B09 MOG Anti Lag
case scenario
when 'rgss3_full', 'rgss3_wrapper'
  event = Game_Event.new
  event.send(:anti_lag_initial_setup)
  range = event.instance_variable_get(:@antilag_range)
  report.value('antilag', range)
  report.value('antilag_loop', event.instance_variable_get(:@loop_map))
  margin = scenario == 'rgss3_wrapper' ? 2 : 0
  report.check('anti-lag range from the Graphics size', range,
               [-margin, Graphics.width / 32 - 1 + margin, Graphics.height / 32 - 1 + margin])
  report.check('anti-lag can update', event.instance_variable_get(:@can_update), true)
  report.check('anti-lag loop flag', event.instance_variable_get(:@loop_map), scenario == 'rgss3_wrapper')
  if scenario == 'rgss3_wrapper'
    report.check_true('the method stays private', Game_Event.private_method_defined?(:anti_lag_initial_setup))
    report.check('Game_Event keeps its superclass', Game_Event.superclass, Object)
  else
    report.check('Game_Event keeps its superclass', Game_Event.superclass, Game_Character)
  end
else
  report.check_true('Game_Event is not created', !shells_own_constant?(Object, :Game_Event))
end

# B10 YSE Patch System
if scenario == 'rgss3_full'
  configuration = YSE::PATCH_SYSTEM::LOAD_CONFIGURATION
  report.check('YSE quit_fake disabled', configuration[:quit_fake], false)
  report.check('YSE other settings kept', configuration[:other], 1)
else
  report.check_true('YSE is not created', !shells_own_constant?(Object, :YSE))
end

# B11 KGC
report.check('KGC::BitmapExtension::DEFAULT_MODE', KGC::BitmapExtension::DEFAULT_MODE,
             scenario == 'rgss3_full' ? 3 : 0)

# B12 MessageEnhance
[:OK1, :OB1, :OK2, :OB2, :OK3, :OB3, :OB4].each do |name|
  report.check("MessageEnhance::#{name}", MessageEnhance.const_get(name), false)
end
report.check('MessageEnhance.invisible', MessageEnhance.invisible, false)

# B13 ZiifSaveLayoutA
report.check('ZiifSaveLayoutA constants',
             [ZiifSaveLayoutA::File_column, ZiifSaveLayoutA::File_row, ZiifSaveLayoutA::D_Area, ZiifSaveLayoutA::D_Story],
             [2, 5, false, false])
background = ZiifSaveLayoutA.save_background_bitmap
report.check('save_background_bitmap size', [background.width, background.height], [48, 48])
report.check_true('background bitmaps are new each call',
                  !background.equal?(ZiifSaveLayoutA.save_background_bitmap) &&
                  !ZiifSaveLayoutA.load_background_bitmap.equal?(ZiifSaveLayoutA.load_background_bitmap))
loaded = ZiifSaveLayoutA.load_background_bitmap
report.check('load_background_bitmap size', [loaded.width, loaded.height], [48, 48])
if scenario == 'rgss3_full'
  report.check('Window_ZiifSaveFile#draw_save_bitmap draws nothing', Window_ZiifSaveFile.new.draw_save_bitmap(1, 2), nil)
else
  report.check_true('Window_ZiifSaveFile is not created', !shells_own_constant?(Object, :Window_ZiifSaveFile))
end

# B14 HN_Light / Sprite_Dark (TB11)
if shapes_conflict
  report.check_true('HN_Light class left alone', HN_Light.instance_of?(Class))
else
  light = report.no_error('HN_Light::Light.new(0)') { HN_Light::Light.new(0) }
  report.no_error('HN_Light::Light.new(0, 2)') { HN_Light::Light.new(0, 2) }
  if light
    report.check('HN_Light readers', [light.bitmap, light.cells, light.width, light.height, light.ox, light.oy],
                 [nil, nil, nil, nil, nil, nil])
    report.check('HN_Light#dispose', light.dispose, nil)
  end
end
report.check('Sprite_Dark superclass', Sprite_Dark.superclass, Sprite)
viewport = Viewport.new(0, 0, 32, 32)
[nil, viewport].each do |port|
  dark = report.no_error("Sprite_Dark.new(#{port ? 'viewport' : 'no viewport'})") do
    port ? Sprite_Dark.new(port) : Sprite_Dark.new
  end
  next unless dark

  report.check('Sprite_Dark size', [dark.instance_variable_get(:@width), dark.instance_variable_get(:@height)],
               [Graphics.width, Graphics.height])
  report.check('Sprite_Dark#add_light', dark.add_light(:player), nil)
  report.check('Sprite_Dark#refresh', dark.refresh, nil)
  dark.dispose
  report.check_true('Sprite_Dark disposes like a Sprite', dark.disposed?)
end
viewport.dispose

# B15 InputMouse (TB12)
[nil, :left, 1].each do |argument|
  report.check("InputMouse buttons (#{argument.inspect})",
               [InputMouse.press?(argument), InputMouse.trigger?(argument), InputMouse.repeat?(argument),
                InputMouse.input_time(argument)],
               [false, false, false, -1])
end
report.check('InputMouse position', [InputMouse.x, InputMouse.y, InputMouse.set_pos(nil, :x)], [0, 0, false])
report.check('InputMouse misc', [InputMouse.input?, InputMouse.wheel_delta, InputMouse.update, InputMouse.fullscreen?],
             [false, 0, nil, true])

report.finish(scenario)
