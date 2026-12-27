# rgss_plugin_stubs.rb
# Postload (runs after the game's scripts, just before Main) for every
# profile, the plain-RGSS generic recipe included.
#
# Community plugins written for Windows either fail quietly on iOS/macOS
# (save previews or map captures written to unwritable places, Win32 window
# metrics, DLL calls) or stop the game outright (NoMethodError on a
# Windows-only call, NameError on a constant a DLL was meant to define).
# Each block below turns one known entry point into an inert version, or
# leaves a neutral shell of the module/class the plugin expects, so the game
# boots and its menus draw -- without the native feature (no light effects,
# no captures, no mouse).
#
# Ground rules, shared by every block:
# * Blocks are independent. A failure is logged in one line and the next
#   block still runs; the script itself never raises.
# * A shell has the shape of the real plugin (module or class, same
#   superclass), so a game that loads its scripts after this postload (folder
#   loaders, Essentials v20+) can reopen it. A name that already exists with
#   another shape is left alone and logged.
# * No globals and nothing added to Ruby core classes; Bitmap is the only
#   engine class touched (exportBitmap, _draw_text, _text_size).
# * Nothing is printed on the normal path, no Ruby warnings, and running the
#   file twice leaves the same state.
# * Constants are only probed with const_defined?, never by reference: the
#   engine's const_missing hook would answer a missing one with a truthy
#   null object.
# Must parse and run on Ruby 1.8.7, 1.9 and 3.x.

lambda do
  quiet = $VERBOSE
  $VERBOSE = nil # constant and method replacements below are deliberate
  begin
    log = lambda do |text|
      System.puts("[rgss_plugin_stubs] #{text}") if defined?(System) && System.respond_to?(:puts)
    end

    # True when `owner` itself defines `name` (no lookup through ancestors,
    # Object or const_missing).
    own_constant = lambda do |owner, name|
      if RUBY_VERSION < '1.9'
        owner.const_defined?(name)
      else
        owner.const_defined?(name, false)
      end
    end

    # A module named `name` inside `owner`: the existing one, or a new shell.
    shell_module = lambda do |owner, name|
      if own_constant.call(owner, name)
        found = owner.const_get(name)
        raise TypeError, "#{name} already exists as a #{found.class}, not a module" unless found.instance_of?(Module)

        found
      else
        owner.const_set(name, Module.new)
      end
    end

    # A class named `name` inside `owner` deriving from `parent` (Object when
    # nil): the existing one, or a new shell.
    shell_class = lambda do |owner, name, parent|
      if own_constant.call(owner, name)
        found = owner.const_get(name)
        raise TypeError, "#{name} already exists as a #{found.class}, not a class" unless found.is_a?(Class)
        raise TypeError, "#{name} already exists but does not derive from #{parent}" if parent && !(found <= parent)

        found
      else
        owner.const_set(name, Class.new(parent || Object))
      end
    end

    # Replaces a constant's value without the "already initialized" warning.
    force_constant = lambda do |owner, name, value|
      owner.send(:remove_const, name) if own_constant.call(owner, name)
      owner.const_set(name, value)
    end

    # Exceptions that must keep travelling: quitting, signals, out of memory
    # and the F12 reset (Reset on RGSS1/2, RGSSReset on RGSS3).
    fatal = lambda do |raised|
      raised.is_a?(SystemExit) || raised.is_a?(SignalException) || raised.is_a?(NoMemoryError) ||
        raised.class.name.to_s =~ /\A(?:RGSS)?Reset\z/
    end

    install = lambda do |label, body|
      begin
        body.call
      rescue Exception => e # rubocop:disable Lint/RescueException -- engine errors (SDLError...) are not StandardErrors
        raise if fatal.call(e)

        log.call("#{label} skipped: #{e.class}: #{e.message}")
      end
    end

    # B01 Game.msgbox -- only for a game that has a Game namespace without
    # msgbox: forward to the engine's message box.
    install.call('Game.msgbox', lambda do
      next unless own_constant.call(Object, :Game)

      game = Object.const_get(:Game)
      next if game.respond_to?(:msgbox, true)

      class << game
        def msgbox(*args)
          if Kernel.respond_to?(:msgbox)
            Kernel.msgbox(*args)
          elsif Kernel.respond_to?(:p)
            Kernel.p(*args)
          elsif defined?(System) && System.respond_to?(:puts)
            System.puts(args.join)
          end
        end
      end
    end)

    # B02 Map_Saver (map screenshot plugin): every action does nothing, and
    # its two hot keys get a button number no Input query ever reports.
    install.call('Map_Saver', lambda do
      saver = shell_class.call(Object, :Map_Saver, nil)
      saver.class_eval do
        def initialize(_map_id = 0, _x = 0, _y = 0); end

        def set_scale(*_args)
          nil
        end

        def mapshot(*_args)
          nil
        end

        def screenshot(*_args)
          nil
        end
      end
      settings = shell_module.call(shell_module.call(Object, :TH), :Map_Saver)
      unreachable_button = 0x00FF_FFFF # above any RGSS button, VK or SDL code
      force_constant.call(settings, :Mapshot_Button, unreachable_button)
      force_constant.call(settings, :Screenshot_Button, unreachable_button)
    end)

    # B03 Save-preview pictures: fresh placeholder bitmaps, no disk access.
    install.call('Cache save previews', lambda do
      cache = shell_module.call(Object, :Cache)
      class << cache
        def bitmap_save_ss(*_args)
          picture = Bitmap.new(205, 150)
          light = Color.new(176, 176, 176)
          dark = Color.new(72, 72, 72)
          if picture.respond_to?(:gradient_fill_rect)
            picture.gradient_fill_rect(picture.rect, light, dark, true)
          else
            150.times do |row|
              shade = 176 - (row * 104 / 149)
              picture.fill_rect(0, row, 205, 1, Color.new(shade, shade, shade))
            end
          end
          begin
            picture.draw_text(0, 0, 205, 150, 'Save File', 1)
          rescue StandardError
            # A missing font only costs the label.
          end
          picture
        end

        def savefile_picture(*_args)
          Bitmap.new(160, 120)
        end
      end
    end)

    # B04 DataManager.make_thumbnail (RGSS3 save-thumbnail plugins): no Save
    # folder is created or listed; the plugin's state is left valid.
    install.call('DataManager.make_thumbnail', lambda do
      next unless defined?(System) && System.respond_to?(:rpg_version) && System.rpg_version.to_i > 2
      next unless own_constant.call(Object, :DataManager)

      manager = Object.const_get(:DataManager)
      next unless manager.respond_to?(:make_thumbnail, true)

      class << manager
        def make_thumbnail(*_args)
          @thumbnails = {}
          @current_thumbnail = Bitmap.new(1, 1)
          @dummy_thumbnail = Bitmap.new(1, 1)
          nil
        end
      end
    end)

    # B05 Bitmap#exportBitmap: writes this bitmap's own pixels to the
    # requested file through the engine when it can; never raises.
    install.call('Bitmap#exportBitmap', lambda do
      Bitmap.class_eval do
        def exportBitmap(filename, _format = nil, _background = nil)
          target = filename.to_s
          if respond_to?(:to_file)
            to_file(target)
          elsif defined?(Graphics) && Graphics.respond_to?(:screenshot)
            Graphics.screenshot(target)
          end
          nil
        rescue Exception => e # rubocop:disable Lint/RescueException -- SDL/PhysFS errors are not StandardErrors
          raise if e.is_a?(SystemExit) || e.is_a?(SignalException) || e.is_a?(NoMemoryError) ||
                   e.class.name.to_s =~ /\A(?:RGSS)?Reset\z/

          nil
        end
      end
    end)

    # B06 Bitmap#_draw_text / #_text_size for plugins that call them without
    # defining them. They reach the engine's native methods, captured by
    # platform_compat.rb before any game script ran, so a plugin wrapper of
    # draw_text that calls _draw_text cannot recurse into itself. A game's own
    # definition (public or private) is never touched.
    install.call('Bitmap#_draw_text', lambda do
      [[:_draw_text, :fgplay_native_draw_text, :draw_text],
       [:_text_size, :fgplay_native_text_size, :text_size]].each do |name, native, current|
        next if Bitmap.method_defined?(name) || Bitmap.private_method_defined?(name)

        source = Bitmap.private_method_defined?(native) || Bitmap.method_defined?(native) ? native : current
        next unless Bitmap.private_method_defined?(source) || Bitmap.method_defined?(source)

        Bitmap.send(:alias_method, name, source)
        Bitmap.send(:public, name)
      end
    end)

    # B07 Wora_NSS (save system): never take screenshots or premade images.
    install.call('Wora_NSS', lambda do
      save_system = shell_module.call(Object, :Wora_NSS)
      force_constant.call(save_system, :SCREENSHOT_IMAGE, false)
      force_constant.call(save_system, :PREMADE_IMAGE, false)
    end)

    # B08 TKTK_Bitmap blend_blt (DLL blending): does nothing, whether it is
    # mixed into a class or called on the module itself.
    install.call('TKTK_Bitmap', lambda do
      blending = shell_module.call(Object, :TKTK_Bitmap)
      blending.module_eval do
        def blend_blt(_dest, _x, _y, _source, _rect, _blend_type = 0, _opacity = 255)
          nil
        end

        def self.blend_blt(_dest, _x, _y, _source, _rect, _blend_type = 0, _opacity = 255)
          nil
        end
      end
    end)

    # B09 MOG Anti Lag: replaces the Win32 window-size query with the
    # Graphics size when the plugin sets up an event's update range.
    install.call('MOG Anti Lag', lambda do
      next unless own_constant.call(Object, :Game_Event)

      event_class = Object.const_get(:Game_Event)
      next unless event_class.is_a?(Class)

      hidden = event_class.private_method_defined?(:anti_lag_initial_setup)
      next unless hidden || event_class.method_defined?(:anti_lag_initial_setup)

      event_class.class_eval do
        def anti_lag_initial_setup(*_args)
          @can_update = true
          map = $game_map
          horizontal = map.respond_to?(:loop_horizontal?) && map.loop_horizontal?
          vertical = map.respond_to?(:loop_vertical?) && map.loop_vertical?
          @loop_map = horizontal || vertical ? true : false
          margin = 0
          if Object.const_defined?(:MOG_ANTI_LAG)
            settings = Object.const_get(:MOG_ANTI_LAG)
            known = if RUBY_VERSION < '1.9'
                      settings.const_defined?(:UPDATE_OUT_SCREEN_RANGE)
                    else
                      settings.const_defined?(:UPDATE_OUT_SCREEN_RANGE, false)
                    end
            margin = settings.const_get(:UPDATE_OUT_SCREEN_RANGE).to_i if settings.is_a?(Module) && known
          end
          @antilag_range = [-margin, Graphics.width / 32 - 1 + margin, Graphics.height / 32 - 1 + margin]
        end
      end
      event_class.send(:private, :anti_lag_initial_setup) if hidden
    end)

    # B10 YSE Patch System: never fake the quit command.
    install.call('YSE Patch System', lambda do
      next unless own_constant.call(Object, :YSE)

      yse = Object.const_get(:YSE)
      next unless yse.is_a?(Module) && own_constant.call(yse, :PATCH_SYSTEM)

      patch = yse.const_get(:PATCH_SYSTEM)
      next unless patch.is_a?(Module) && own_constant.call(patch, :LOAD_CONFIGURATION)

      configuration = patch.const_get(:LOAD_CONFIGURATION)
      next unless configuration.respond_to?(:[]=)

      if configuration.frozen?
        force_constant.call(patch, :LOAD_CONFIGURATION, configuration.merge(:quit_fake => false))
      else
        configuration[:quit_fake] = false
      end
    end)

    # B11 KGC Bitmap Extension: a default drawing mode when none was set.
    install.call('KGC BitmapExtension', lambda do
      extension = shell_module.call(shell_module.call(Object, :KGC), :BitmapExtension)
      extension.const_set(:DEFAULT_MODE, 0) unless own_constant.call(extension, :DEFAULT_MODE)
    end)

    # B12 MessageEnhance: every DLL-backed option off.
    install.call('MessageEnhance', lambda do
      enhance = shell_module.call(Object, :MessageEnhance)
      [:OK1, :OB1, :OK2, :OB2, :OK3, :OB3, :OB4].each do |option|
        force_constant.call(enhance, option, false)
      end
      class << enhance
        def invisible(*_args)
          false
        end
      end
    end)

    # B13 ZiifSaveLayoutA: the plugin's layout values, blank backgrounds and
    # no save screenshots.
    install.call('ZiifSaveLayoutA', lambda do
      layout = shell_module.call(Object, :ZiifSaveLayoutA)
      force_constant.call(layout, :File_column, 2)
      force_constant.call(layout, :File_row, 5)
      force_constant.call(layout, :D_Area, false)
      force_constant.call(layout, :D_Story, false)
      class << layout
        def save_background_bitmap(*_args)
          Bitmap.new(48, 48)
        end

        def load_background_bitmap(*_args)
          Bitmap.new(48, 48)
        end
      end
      if own_constant.call(Object, :Window_ZiifSaveFile)
        window = Object.const_get(:Window_ZiifSaveFile)
        if window.is_a?(Class)
          window.class_eval do
            def draw_save_bitmap(*_args)
              nil
            end
          end
        end
      end
    end)

    # B14 HN_Light: lights that hold nothing and a darkness sprite that
    # draws nothing ("no light effect").
    install.call('HN_Light', lambda do
      light = shell_class.call(shell_module.call(Object, :HN_Light), :Light, nil)
      light.class_eval do
        def initialize(_light_type, _zoom = 1); end

        def bitmap
          nil
        end

        def cells
          nil
        end

        def width
          nil
        end

        def height
          nil
        end

        def ox
          nil
        end

        def oy
          nil
        end

        def dispose
          nil
        end
      end
    end)

    install.call('Sprite_Dark', lambda do
      darkness = shell_class.call(Object, :Sprite_Dark, Sprite)
      darkness.class_eval do
        def initialize(viewport = nil)
          super(viewport)
          @width = Graphics.width
          @height = Graphics.height
        end

        def add_light(*_args)
          nil
        end

        def <<(*_args)
          self
        end

        def refresh(*_args)
          nil
        end
      end
    end)

    # B15 InputMouse: a mouse that never moves and never clicks.
    install.call('InputMouse', lambda do
      mouse = shell_module.call(Object, :InputMouse)
      class << mouse
        def x(*_args)
          0
        end

        def y(*_args)
          0
        end

        def set_pos(*_args)
          false
        end

        def press?(*_args)
          false
        end

        def trigger?(*_args)
          false
        end

        def repeat?(*_args)
          false
        end

        def input_time(*_args)
          -1
        end

        def input?(*_args)
          false
        end

        def wheel_delta(*_args)
          0
        end

        def update(*_args)
          nil
        end

        def fullscreen?(*_args)
          true
        end
      end
    end)
  ensure
    $VERBOSE = quiet
  end
end.call
