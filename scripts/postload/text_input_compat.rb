# Native Unicode adapter discovered from a window's desktop API capabilities.
# Loaded for every XP project. Modern windows continue to consume Input.gets
# themselves; no title allowlist and no second consumer are installed for them.
unless defined?(RUNNER_RUBY18_TEXT_INPUT_COMPAT)
  RUNNER_RUBY18_TEXT_INPUT_COMPAT = true
  module RunnerRuby18TextInputCompat
    CAPABILITY = 'ios_text_input_session_v4'.freeze
    TEXT_NAVIGATION_KEY_CODES = [
      0x08, 0x09, 0x0D, 0x1B,
      0x23, 0x24, 0x25, 0x26, 0x27, 0x28,
      0x2E, 0x10, 0x11, 0x12,
      0xA0, 0xA1, 0xA2, 0xA3, 0xA4, 0xA5
    ].freeze

    def self.owner_key(owner)
      owner.nil? ? :anonymous : owner.__id__
    rescue StandardError
      :anonymous
    end

    def self.enable_text_input(owner = nil)
      @text_input_owners ||= {}
      was_active = !@text_input_owners.empty?
      @text_input_owners[owner_key(owner)] = true
      return if was_active
      @text_input_active = true
      Input.text_input = true if defined?(Input) && Input.respond_to?(:text_input=)
    rescue StandardError
    end

    def self.disable_text_input(owner = nil)
      @text_input_owners ||= {}
      return unless @text_input_owners.delete(owner_key(owner))
      return unless @text_input_owners.empty?
      return if @text_input_active == false
      @text_input_active = false
      Input.text_input = false if defined?(Input) && Input.respond_to?(:text_input=)
    rescue StandardError
    end

    def self.text_input_active?
      return true if @text_input_owners && !@text_input_owners.empty?
      return true if @text_input_active == true
      return false unless defined?(Input) && Input.respond_to?(:text_input)
      !!Input.text_input
    rescue StandardError
      @text_input_active == true
    end

    def self.suppress_raw_key?(key_code)
      return false unless text_input_active?
      !TEXT_NAVIGATION_KEY_CODES.include?(key_code.to_i)
    rescue StandardError
      false
    end

    def self.consume_pending_text_into(window)
      return false if window.nil?
      return false if window.respond_to?(:active) && !window.active
      return false unless window.respond_to?(:insert)
      pending = if defined?(Input) && Input.respond_to?(:gets)
                  Input.gets.to_s
                else
                  ''
                end
      return false if pending.empty?
      count = 0
      pending.each_char do |char|
        next if char.nil? || char.empty?
        code = char.respond_to?(:ord) ? char.ord : char[0].to_i
        next if [0x0D, 0x0A, 0x08, 0x1B].include?(code)
        window.insert(char)
        count += 1
      end
      # Window_TextEntry#insert already refreshes after a successful edit.
      # Refreshing the whole bitmap again here doubled the UIKit typing cost.
      count > 0
    rescue StandardError
      false
    end

    # The engine's repeatex? starts after the repeat delay: a short press only
    # triggers.
    def self.key?(code)
      Input.triggerex?(code) || Input.repeatex?(code)
    end

    # Legacy Essentials keyboard windows poll all 256 Win32 virtual keys and
    # call MapVirtualKey/ToUnicode every frame. UIKit already supplies the
    # composed Unicode stream, so executing that desktop path duplicates
    # characters and can starve audio while Xcode prints hundreds of calls.
    # Preserve only the window's cursor blink/navigation/editing behavior.
    def self.update_native_window(window)
      return false unless text_input_active?
      return false if window.nil?
      helper = window.instance_variable_get(:@helper)
      return false if helper.nil? || !helper.respond_to?(:cursor)
      return true if window.respond_to?(:active) && !window.active

      text_was_inserted = consume_pending_text_into(window)

      frame = window.instance_variable_get(:@frame).to_i + 1
      frame %= 20
      window.instance_variable_set(:@frame, frame)
      if !text_was_inserted && (frame % 10) == 0 &&
         window.respond_to?(:refresh)
        window.refresh
      end

      navigation = begin
        if key?(0x25) && helper.cursor > 0
          helper.cursor -= 1
          true
        elsif key?(0x27) && helper.cursor < window.text.scan(/./m).length
          helper.cursor += 1
          true
        elsif (key?(0x26) || key?(0x24)) && helper.cursor > 0
          helper.cursor = 0
          true
        elsif key?(0x28) || key?(0x23)
          length = window.text.scan(/./m).length
          changed = helper.cursor < length
          helper.cursor = length if changed
          changed
        elsif key?(0x08)
          window.delete if window.respond_to?(:delete)
          return true
        elsif key?(0x2E)
          window.deleteAtCursor if window.respond_to?(:deleteAtCursor)
          return true
        else
          false
        end
      rescue StandardError
        false
      end

      if navigation
        window.instance_variable_set(:@frame, 0)
        window.refresh if window.respond_to?(:refresh)
        return true
      end
      true
    rescue StandardError
      false
    end

    # Wraps the game's keyboard text window, once. Returns true when the
    # window class exists (wrapped now or earlier).
    def self.install_window_patch
      return false unless defined?(Window_TextEntry_Keyboard) &&
                          Window_TextEntry_Keyboard.is_a?(Class)
      Window_TextEntry_Keyboard.class_eval do
        if method_defined?(:update) && !method_defined?(:runner_ios_text_input_update)
          alias runner_ios_text_input_update update
          def update(*args, &block)
            legacy = instance_variable_defined?(:@getKeyboardState) &&
                     @getKeyboardState && @getKeyboardState.respond_to?(:call) &&
                     instance_variable_defined?(:@toUnicode) && @toUnicode &&
                     respond_to?(:insert) && respond_to?(:delete) &&
                     @helper && @helper.respond_to?(:cursor)
            if legacy && (!respond_to?(:active) || active)
              RunnerRuby18TextInputCompat.enable_text_input(self)
              return if RunnerRuby18TextInputCompat.update_native_window(self)
            else
              RunnerRuby18TextInputCompat.disable_text_input(self)
            end
            # The first legacy update constructs the Win32 API handles. A modern
            # window never does so and keeps sole ownership of its text stream.
            runner_ios_text_input_update(*args, &block)
            if instance_variable_defined?(:@getKeyboardState) && @getKeyboardState &&
               @getKeyboardState.respond_to?(:call) && @toUnicode &&
               @toUnicode.respond_to?(:call) && respond_to?(:insert) && respond_to?(:delete) &&
               @helper && @helper.respond_to?(:cursor) && (!respond_to?(:active) || active)
              RunnerRuby18TextInputCompat.enable_text_input(self)
            end
          end
        end
        if method_defined?(:dispose) && !method_defined?(:runner_ios_text_input_dispose)
          alias runner_ios_text_input_dispose dispose
          def dispose(*args, &block)
            begin
              runner_ios_text_input_dispose(*args, &block)
            ensure
              RunnerRuby18TextInputCompat.disable_text_input(self)
            end
          end
        end
      end
      true
    rescue StandardError
      false
    end

    # Some games keep one script section that loads every Data/Scripts/*.rb
    # file and then runs the game, so their text window does not exist yet
    # when this file runs. Graphics.update then installs the patch once
    # those scripts have loaded, right after the frame the game asked for.
    LATE_INSTALL_FRAMES = 120

    def self.arm_late_install
      return false if @late_armed || defined?(Game_Temp) || !defined?(Graphics)
      meta = class << Graphics; self; end
      return false unless meta.method_defined?(:update)
      @late_armed = true
      @late_frames = 0
      meta.send(:alias_method, :runner_text_input_before_late_update, :update)
      meta.send(:define_method, :update) do |*args|
        result = runner_text_input_before_late_update(*args)
        RunnerRuby18TextInputCompat.late_install unless RunnerRuby18TextInputCompat.late_done?
        result
      end
      true
    rescue StandardError
      false
    end

    def self.late_done?
      @late_done == true
    end

    def self.late_install
      return unless defined?(Game_Temp)
      @late_frames = @late_frames.to_i + 1
      @late_done = true if install_window_patch || @late_frames >= LATE_INSTALL_FRAMES
    rescue StandardError
      @late_done = true
    end
  end
end

RunnerRuby18TextInputCompat.install_window_patch
RunnerRuby18TextInputCompat.arm_late_install
