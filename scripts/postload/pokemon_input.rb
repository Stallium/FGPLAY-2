# -*- coding: utf-8 -*-
#==============================================================================
# pokemon_input.rb - FGplay 2 engine postload: input adaptation layer
#==============================================================================
# Written for FGplay 2.
#
# The engine evaluates this file once per Ruby VM, right before the game's
# last script section. Games packed in Scripts.rxdata already have almost all
# of their classes at that point; games that load loose Data/Scripts/*.rb
# files from a single bootstrap section have almost none of them yet.
#
# Capabilities (each one installs on its own; a failure is logged and the
# remaining ones still install):
#
#   Input routing   On Pokemon Essentials games, and on every launch that
#                   carries a profile, the public Input API answers from the
#                   engine snapshot (Input.engine_*) instead of the game's
#                   Ruby module that polls Win32 key state.
#   Game's own keys What the game added to Input.update (screen capture, its
#                   turbo, its mouse...) still runs, after that snapshot.
#   Touch tokens    A direct touch on the game picture is resolved, once per
#                   input frame, into a one-shot Input.trigger? answer for the
#                   control under the finger ("token").
#   Touch adapters  Selectable windows, message windows and the certified
#                   Pokemon Realidea scenes decide what a touch means.
#   Text entry      Backspace reaches Essentials keyboard text windows.
#   Pokemon Anil    60 FPS clock, Windows updater bridge, running pace.
#
# Rules this file keeps: it must parse and run on MRI 1.8.7 (as patched by the
# engine), 1.9.3 and 3.1; it never evaluates strings, never hooks global
# callbacks (method_added, const_missing...), never calls Win32 functions and
# defines no top-level name other than the container module below. Running
# it twice in one VM changes nothing.
#==============================================================================

module Fgp2InputLayer
  # Defined on the first evaluation only (a second one must not warn).
  unless instance_variable_defined?(:@tags_defined)
    TOUCH_TAG = '[direct_touch] '
    NOTE_TAG = '[input_layer] '
    @tags_defined = true
  end

  #----------------------------------------------------------------------------
  # Diagnostics and small shared helpers
  #----------------------------------------------------------------------------

  # Writes one line to the engine log. Logging never raises.
  def self.say(line)
    if defined?(MKXP) && MKXP.respond_to?(:puts)
      MKXP.puts(line)
    elsif defined?(System) && System.respond_to?(:puts)
      System.puts(line)
    else
      $stdout.puts(line)
    end
    nil
  rescue StandardError
    nil
  end

  # Reports an internal failure of an adapter at most once per adapter, so
  # a broken scene cannot flood the log every frame.
  def self.trouble(where, error)
    @troubles ||= {}
    return if @troubles[where]
    @troubles[where] = true
    say(NOTE_TAG + where + ' failed closed: ' + error.class.name + ': ' +
        error.message.to_s)
  end

  # Runs one installation step; a failure is logged and swallowed so the
  # next capability still gets its chance (the engine treats an exception
  # escaping this file as a broken compatibility layer).
  def self.attempt(label)
    yield
  rescue StandardError, ScriptError => error
    say(NOTE_TAG + label + ' not installed: ' + error.class.name + ': ' +
        error.message.to_s)
    nil
  end

  # Value of a constant defined directly in +mod+ (no ancestor lookup), or
  # nil. Ruby 1.8's const_defined? already ignores ancestors; 1.9+ needs the
  # explicit +false+.
  def self.own_const(mod, name)
    if RUBY_VERSION < '1.9'
      mod.const_defined?(name) ? mod.const_get(name) : nil
    else
      mod.const_defined?(name, false) ? mod.const_get(name, false) : nil
    end
  rescue StandardError
    nil
  end

  # RGSS button values used for tokens; RGSS1/2 integers, RGSS3 symbols.
  def self.button(name, fallback)
    value = defined?(Input) ? own_const(Input, name) : nil
    value.nil? ? fallback : value
  end

  def self.confirm_button
    button(:C, 13)
  end

  # Profile written by the host into the managed directory; '' when absent.
  def self.read_profile
    return '' unless defined?(MKXP) && MKXP.respond_to?(:managed_config_dir)
    folder = MKXP.managed_config_dir
    return '' if folder.nil? || folder.to_s.empty?
    path = File.join(folder.to_s, '.certified-profile')
    return '' unless File.file?(path)
    File.read(path).to_s.strip
  rescue StandardError
    ''
  end

  def self.profile
    @profile || ''
  end

  # Plays Essentials' cursor sound when the game defines it.
  def self.cursor_sound
    return unless Object.private_method_defined?(:pbPlayCursorSE) ||
                  Object.method_defined?(:pbPlayCursorSE)
    __send__(:pbPlayCursorSE)
  rescue StandardError
    nil
  end

  #----------------------------------------------------------------------------
  # Hooks: method wrapping that survives repeated installation
  #----------------------------------------------------------------------------
  # Every wrapped original is kept under its own fresh private name, so two
  # wrapped classes on one inheritance chain never call each other's copy.
  module Hooks
    @serial ||= 0
    @marks ||= {}
    @no_args ||= [].freeze

    # Runs the block once for each (owner, purpose) pair, then remembers it.
    def self.once(owner, purpose)
      seen = (@marks[purpose] ||= {})
      return false if seen[owner]
      yield
      seen[owner] = true
      true
    end

    def self.visibility(owner, name)
      return :private if owner.private_method_defined?(name)
      return :protected if owner.protected_method_defined?(name)
      :public
    end

    # Copies the current definition of +name+ to a fresh private name.
    def self.stash(owner, name, purpose)
      @serial += 1
      hidden = ('fgp2_' + purpose + '_' + @serial.to_s).to_sym
      owner.send(:alias_method, hidden, name)
      owner.send(:private, hidden)
      hidden
    end

    # Ruby 2.7+ only: lets keyword arguments travel through a rest splat.
    def self.keep_keywords(body)
      body.ruby2_keywords if body.respond_to?(:ruby2_keywords)
      body
    end

    # +name+ becomes: run the original, then hook.call(receiver, result,
    # arguments) whose value is returned to the caller.
    def self.after(owner, name, purpose, &hook)
      once(owner, purpose + '#' + name.to_s) do
        scope = visibility(owner, name)
        hidden = stash(owner, name, purpose)
        none = @no_args
        if owner.instance_method(hidden).arity == 0
          owner.send(:define_method, name) do |&block|
            hook.call(self, __send__(hidden, &block), none)
          end
        else
          body = proc do |*args, &block|
            hook.call(self, __send__(hidden, *args, &block), args)
          end
          owner.send(:define_method, name, &keep_keywords(body))
        end
        owner.send(scope, name)
      end
    end

    # +name+ becomes hook.call(receiver, arguments, block, hidden_name); the
    # hook decides whether and how the original runs.
    def self.around(owner, name, purpose, &hook)
      once(owner, purpose + '#' + name.to_s) do
        scope = visibility(owner, name)
        hidden = stash(owner, name, purpose)
        body = proc do |*args, &block|
          hook.call(self, args, block, hidden)
        end
        owner.send(:define_method, name, &keep_keywords(body))
        owner.send(scope, name)
      end
    end
  end

  #----------------------------------------------------------------------------
  # Shape: screen geometry of windows, sprites and list items
  #----------------------------------------------------------------------------
  # Boxes are [left, top, width, height] in RGSS screen coordinates; a point
  # is inside when left <= x < left + width and top <= y < top + height.
  # Anything that cannot be measured yields nil, which means "not touchable".
  module Shape
    def self.inside?(box, x, y)
      x >= box[0] && x < box[0] + box[2] && y >= box[1] && y < box[1] + box[3]
    end

    # Common part of two boxes, nil when they do not overlap.
    def self.overlap(a, b)
      left = a[0] > b[0] ? a[0] : b[0]
      top = a[1] > b[1] ? a[1] : b[1]
      right = a[0] + a[2] < b[0] + b[2] ? a[0] + a[2] : b[0] + b[2]
      bottom = a[1] + a[3] < b[1] + b[3] ? a[1] + a[3] : b[1] + b[3]
      return nil if right <= left || bottom <= top
      [left, top, right - left, bottom - top]
    end

    # Numeric reader that may be missing (missing or nil counts as 0).
    def self.number(obj, name)
      return 0 unless obj.respond_to?(name)
      value = obj.__send__(name)
      value.nil? ? 0 : value
    end

    def self.gone?(obj)
      obj.respond_to?(:disposed?) && obj.disposed?
    end

    def self.hidden?(obj)
      obj.respond_to?(:visible) && !obj.visible
    end

    def self.closed?(obj)
      obj.respond_to?(:openness) && !(number(obj, :openness) > 0)
    end

    def self.alive?(obj)
      !obj.nil? && !gone?(obj) && !hidden?(obj)
    rescue StandardError
      false
    end

    # Where the object's viewport puts it on screen:
    #   nil                      the object has no viewport
    #   false                    the viewport shows nothing
    #   [origin_x, origin_y, clip_box]
    def self.viewport_frame(obj)
      port = obj.respond_to?(:viewport) ? obj.viewport : nil
      return nil if port.nil?
      return false if gone?(port) || hidden?(port)
      area = port.rect
      return false unless area.width > 0 && area.height > 0
      [area.x - number(port, :ox), area.y - number(port, :oy),
       [area.x, area.y, area.width, area.height]]
    end

    # Sprite-like objects scale their source rectangle. Windows (including
    # Essentials' SpriteWindow, which has zoom readers but no src_rect) are
    # measured by their own width and height.
    def self.scaled?(obj)
      (obj.respond_to?(:zoom_x) || obj.respond_to?(:zoom_y)) &&
        obj.respond_to?(:src_rect)
    end

    def self.scaled_box(obj, base_x, base_y, tall)
      if obj.respond_to?(:angle)
        turn = obj.angle.to_f % 360
        return nil if turn > 0.001 && turn < 359.999
      end
      zoom_x = obj.respond_to?(:zoom_x) ? obj.zoom_x.to_f : 1.0
      zoom_y = obj.respond_to?(:zoom_y) ? obj.zoom_y.to_f : 1.0
      return nil unless zoom_x > 0 && zoom_y > 0
      source = obj.src_rect
      return nil if source.nil? || !(source.width > 0) || !(source.height > 0)
      [base_x + obj.x - number(obj, :ox) * zoom_x,
       base_y + obj.y - number(obj, :oy) * zoom_y,
       source.width * zoom_x,
       (tall || source.height) * zoom_y]
    end

    def self.plain_box(obj, base_x, base_y, tall)
      width = number(obj, :width)
      height = number(obj, :height)
      [:src_rect, :bitmap].each do |reader|
        break if width > 0 && height > 0
        source = obj.respond_to?(reader) ? obj.__send__(reader) : nil
        next if source.nil?
        width = source.width unless width > 0
        height = source.height unless height > 0
      end
      height = tall if tall
      return nil unless width > 0 && height > 0
      [base_x + obj.x, base_y + obj.y, width, height]
    end

    # Visible screen box of a window or sprite; +tall+ overrides the height
    # (Realidea's load panels draw a taller bitmap than they occupy).
    def self.object_box(obj, tall = nil)
      return nil if obj.nil? || gone?(obj) || hidden?(obj) || closed?(obj)
      frame = viewport_frame(obj)
      return nil if frame == false
      base_x = frame ? frame[0] : 0
      base_y = frame ? frame[1] : 0
      box = if scaled?(obj)
              scaled_box(obj, base_x, base_y, tall)
            else
              plain_box(obj, base_x, base_y, tall)
            end
      return nil if box.nil?
      frame ? overlap(box, frame[2]) : box
    rescue StandardError
      nil
    end

    # Number of entries of a list window.
    def self.item_count(win)
      count = if win.respond_to?(:itemCount)
                win.itemCount
              elsif win.respond_to?(:item_max)
                win.item_max
              elsif win.respond_to?(:commands) &&
                    win.commands.respond_to?(:length)
                win.commands.length
              else
                win.instance_variable_get(:@item_max)
              end
      count.to_i
    end

    # Can this window react to a touch right now?
    def self.selectable?(win)
      return false if gone?(win) || hidden?(win) || closed?(win)
      return false unless win.respond_to?(:active) && win.active
      return false unless win.respond_to?(:index)
      return false if win.instance_variable_get(:@ignore_input)
      item_count(win) > 0
    rescue StandardError
      false
    end

    # Arbitration layer: viewport z first, window z second.
    def self.layer(win)
      port = win.respond_to?(:viewport) ? win.viewport : nil
      [port.nil? ? 0.0 : number(port, :z).to_f, number(win, :z).to_f]
    end

    #--- list layouts ----------------------------------------------------------
    # :essentials  SpriteWindow_Selectable#itemRect, contents inset by half
    #              of borderX/borderY
    # :vx          Window_Selectable#item_rect (VX, VX Ace, Essentials 19+),
    #              contents inset by the padding and scrolled by ox/oy
    # :classic     stock RGSS1 Window_Selectable: 16 pixel inset, rows of 32,
    #              column width (width / column_max) - 32; only trusted when
    #              the window's own cursor agrees with that layout

    def self.layout_of(win)
      return :essentials if win.respond_to?(:itemRect, true)
      return :vx if win.respond_to?(:item_rect, true)
      return :classic if classic_layout?(win)
      nil
    end

    def self.classic_columns(win)
      columns = win.instance_variable_get(:@column_max)
      items = win.instance_variable_get(:@item_max)
      return nil unless columns.is_a?(Numeric) && items.is_a?(Numeric)
      return nil unless columns > 0 && items > 0
      columns
    end

    def self.classic_cell_width(win, columns)
      win.width / columns - 32
    end

    def self.near?(a, b)
      (a - b).abs < 0.01
    end

    def self.classic_layout?(win)
      columns = classic_columns(win)
      return false if columns.nil?
      cell = classic_cell_width(win, columns)
      return false unless cell > 0
      return false unless number(win, :ox).to_f.abs < 0.01
      current = win.index
      return true if current.nil? || current < 0
      cursor = win.respond_to?(:cursor_rect) ? win.cursor_rect : nil
      return false if cursor.nil?
      near?(cursor.x, (current % columns) * (cell + 32)) &&
        near?(cursor.y, (current / columns) * 32 - number(win, :oy)) &&
        near?(cursor.width, cell) && near?(cursor.height, 32)
    end

    def self.border(win, name)
      win.respond_to?(name, true) ? win.__send__(name).to_f : 32.0
    end

    def self.padding(win)
      [:standard_padding, :padding].each do |name|
        return win.__send__(name).to_f if win.respond_to?(name, true)
      end
      16.0
    end

    # Contents box of a list window (before viewport clipping).
    def self.contents_box(win, layout, left, top)
      case layout
      when :essentials
        across = border(win, :borderX)
        down = border(win, :borderY)
        box = [left + across / 2, top + down / 2,
               win.width - across, win.height - down]
      when :vx
        inset = padding(win)
        box = [left + inset, top + inset,
               win.width - 2 * inset, win.height - 2 * inset]
      else
        box = [left + 16, top + 16, win.width - 32, win.height - 32]
      end
      box[2] > 0 && box[3] > 0 ? box : nil
    end

    # Unclipped screen box of entry +i+, given the contents origin.
    def self.entry_box(win, layout, i, origin_x, origin_y)
      case layout
      when :essentials
        cell = win.__send__(:itemRect, i)
        return nil if cell.nil?
        [origin_x + cell.x, origin_y + cell.y, cell.width, cell.height]
      when :vx
        cell = win.__send__(:item_rect, i)
        return nil if cell.nil?
        [origin_x + cell.x - number(win, :ox), origin_y + cell.y -
          number(win, :oy), cell.width, cell.height]
      else
        columns = classic_columns(win)
        return nil if columns.nil?
        cell = classic_cell_width(win, columns)
        [origin_x + (i % columns) * (cell + 32),
         origin_y + (i / columns) * 32 - number(win, :oy), cell, 32]
      end
    end

    # Index of the entry that holds both ends of the touch, or nil.
    def self.entry_under(win, tap)
      frame = viewport_frame(win)
      return nil if frame == false
      left = (frame ? frame[0] : 0) + win.x
      top = (frame ? frame[1] : 0) + win.y
      layout = layout_of(win)
      return nil if layout.nil?
      contents = contents_box(win, layout, left, top)
      return nil if contents.nil?
      visible = frame ? overlap(contents, frame[2]) : contents
      return nil if visible.nil?
      item_count(win).times do |i|
        box = entry_box(win, layout, i, contents[0], contents[1])
        next if box.nil?
        box = overlap(box, visible)
        return i if box && tap.within?(box)
      end
      nil
    end
  end

  #----------------------------------------------------------------------------
  # Touch: per-input-frame state of the direct touch channel
  #----------------------------------------------------------------------------
  # The engine publishes, for every Input.update, rows
  #   [phase, x, y, start_x, start_y, sequence_string, dragged]
  # (phase 0 began, 1 moved, 2 ended, 3 cancelled). A row that ends without
  # crossing the drag threshold is a tap. Taps live for the input frame that
  # read them; the legacy mouse check may still look at them one frame later.
  module Touch
    # One finished, non-dragged touch.
    class Tap
      attr_reader :sequence, :x, :y, :start_x, :start_y
      # owner     adapter label that resolved the tap (nil = nobody yet)
      # target    object the adapter acted on; index: entry chosen (-1 none)
      # button    RGSS button of the live token, nil when there is none
      # delivered the token was handed to Input.trigger?
      # mouse     the game's own mouse took the tap
      attr_accessor :owner, :target, :index, :button, :delivered, :mouse,
                    :winner, :winner_known

      def initialize(sequence, x, y, start_x, start_y)
        @sequence = sequence
        @x = x
        @y = y
        @start_x = start_x
        @start_y = start_y
        @index = -1
        @delivered = false
        @mouse = false
        @winner_known = false
      end

      def within?(box)
        Shape.inside?(box, @start_x, @start_y) && Shape.inside?(box, @x, @y)
      end
    end

    @none ||= [].freeze
    @current ||= @none   # taps read by the latest Input.update
    @previous ||= @none  # taps of the frame before
    @armed ||= 0         # live tokens among @current
    @modal ||= []        # message windows being displayed (innermost last)
    @frame ||= 0         # bumps whenever a frame with taps begins or ends

    class << self
      attr_reader :current, :previous, :frame
    end

    def self.idle?
      @current.empty?
    end

    # Called by Input.update right after the engine snapshot.
    def self.refresh
      rows = Input.engine_pointer_events
      if rows.nil? || rows.empty?
        return if @current.empty? && @previous.empty?
        rows = nil
      end
      fresh = rows ? read_batch(rows) : @none
      close_frame
      @current = fresh
    rescue StandardError => error
      reject_batch(error)
    end

    def self.read_batch(rows)
      found = nil
      rows.each do |row|
        next unless row.respond_to?(:length) && row.respond_to?(:[])
        next if row.length < 7
        sequence = row[5]
        next if sequence.nil?
        sequence = sequence.to_s
        next if sequence.empty?
        phase = row[0]
        if phase == 3
          Fgp2InputLayer.say(TOUCH_TAG + 'sequence=' + sequence +
                             ' phase=cancelled rgss=(' + row[1].to_s + ',' +
                             row[2].to_s + ')')
        elsif phase == 2 && !row[6]
          (found ||= []) << Tap.new(sequence, row[1], row[2], row[3], row[4])
        end
      end
      found || @none
    end

    # Ends the current frame: one diagnostic line per tap, tokens expire and
    # the taps move to the one-frame mouse window.
    def self.close_frame
      @current.each do |tap|
        tap.button = nil
        describe(tap)
      end
      @previous = @current
      @armed = 0
      @frame += 1
    end

    def self.describe(tap)
      target = tap.target.nil? ? 'none' : tap.target.class.name.to_s
      Fgp2InputLayer.say(TOUCH_TAG + 'sequence=' + tap.sequence +
                         ' phase=ended rgss=(' + tap.x.to_s + ',' +
                         tap.y.to_s + ') start=(' + tap.start_x.to_s + ',' +
                         tap.start_y.to_s + ') adapter=' +
                         (tap.owner || 'none') + ' target=' + target +
                         ' index=' + tap.index.to_s + ' consumed=' +
                         (tap.delivered ? 'true' : 'false'))
    end

    # A batch that cannot be read grants nothing.
    def self.reject_batch(error)
      @current = @none
      @previous = @none
      @armed = 0
      @frame += 1
      Fgp2InputLayer.say(TOUCH_TAG + 'batch rejected error=' +
                         error.class.name)
    end

    # Records that +label+ resolved the tap. A tap is resolved only once.
    def self.claim(tap, label, target, index)
      return false if tap.owner
      tap.owner = label
      tap.target = target
      tap.index = index
      true
    end

    def self.arm(tap, button)
      tap.button = button
      @armed += 1
    end

    # Input.trigger? companion: consumes a token of +button+, or confirms
    # a tap inside the message window being displayed.
    def self.token?(button)
      if @armed > 0
        @current.each do |tap|
          next if tap.button.nil? || tap.button != button
          tap.button = nil
          tap.delivered = true
          @armed -= 1
          return true
        end
      end
      return false if @modal.empty?
      message_confirm?(button)
    rescue StandardError
      false
    end

    def self.message_confirm?(button)
      return false if @current.empty?
      return false unless button == Fgp2InputLayer.confirm_button
      window = @modal.last
      box = Shape.object_box(window)
      return false if box.nil?
      @current.each do |tap|
        next if tap.owner || !tap.within?(box)
        claim(tap, 'message', window, -1)
        tap.delivered = true
        return true
      end
      false
    end

    # Keeps +window+ as the modal message context while the block runs.
    def self.within_modal(window)
      @modal.push(window)
      begin
        yield
      ensure
        @modal.pop
      end
    end

    # A live, visible message window keeps list windows from reacting.
    def self.modal_blocks?
      return false if @modal.empty?
      Shape.alive?(@modal.last)
    end

    # Taps of the latest frame first, then those of the frame before.
    def self.latest_tap
      @current.empty? ? @previous.last : @current.last
    end

    # Cancels a token that has not been handed out yet.
    def self.disarm(tap)
      return false if tap.button.nil?
      tap.button = nil
      @armed -= 1 if @armed > 0
      true
    end
  end

  #----------------------------------------------------------------------------
  # Windows: selectable list windows react to taps on their entries
  #----------------------------------------------------------------------------
  module Windows
    @roots ||= []     # classes whose instances take part in arbitration
    @nesting ||= []   # windows currently inside their own wrapped update
    @pool ||= nil     # [frame, [[window, box, layer], ...]]

    def self.roots
      @roots
    end

    def self.add_root(klass)
      return if @roots.any? { |root| root.equal?(klass) || klass < root }
      @roots.reject! { |root| root < klass }
      @roots << klass
    end

    def self.own_update?(klass)
      (klass.method_defined?(:update) ||
        klass.private_method_defined?(:update)) &&
        klass.instance_method(:update).owner == klass
    end

    # Wraps the class's own update; the touch decision runs after the
    # outermost update of an instance has returned normally.
    def self.wrap(klass)
      return false unless own_update?(klass)
      Hooks.once(klass, 'selectable') do
        scope = Hooks.visibility(klass, :update)
        hidden = Hooks.stash(klass, :update, 'selectable')
        touch = Touch
        windows = self
        if klass.instance_method(hidden).arity == 0
          klass.send(:define_method, :update) do |&block|
            if touch.idle?
              __send__(hidden, &block)
            else
              windows.run(self, hidden, nil, block)
            end
          end
        else
          klass.send(:define_method, :update) do |*args, &block|
            if touch.idle?
              __send__(hidden, *args, &block)
            else
              windows.run(self, hidden, args, block)
            end
          end
        end
        klass.send(scope, :update)
      end
    end

    # Standard roots plus every loaded subclass that has its own update.
    def self.install_defaults
      [:SpriteWindow_Selectable, :Window_Selectable].each do |name|
        klass = Fgp2InputLayer.own_const(Object, name)
        add_root(klass) if klass.is_a?(Class)
      end
      return false if @roots.empty?
      ObjectSpace.each_object(Class) do |klass|
        next unless @roots.any? { |root| klass <= root }
        wrap(klass)
      end
      true
    end

    # Late classes (defined after this postload) join explicitly.
    def self.register(klass)
      return false unless klass.is_a?(Class)
      add_root(klass)
      wrap(klass)
      true
    end

    def self.run(window, hidden, args, block)
      nested = false
      @nesting.each do |other|
        if other.equal?(window)
          nested = true
          break
        end
      end
      @nesting.push(window)
      begin
        result = if args
                   window.__send__(hidden, *args, &block)
                 else
                   window.__send__(hidden, &block)
                 end
      ensure
        @nesting.pop
      end
      consider(window) unless nested
      result
    end

    # Eligible windows of this frame, gathered once per frame on demand.
    def self.candidates
      return @pool[1] if @pool && @pool[0] == Touch.frame
      found = []
      @roots.each do |root|
        ObjectSpace.each_object(root) do |window|
          next unless Shape.selectable?(window)
          box = Shape.object_box(window)
          found << [window, box, Shape.layer(window)] if box
        end
      end
      @pool = [Touch.frame, found]
      found
    end

    # The single topmost eligible window under both ends of the tap;
    # nil when there is none or when the top layer is shared.
    def self.winner(tap)
      return tap.winner if tap.winner_known
      best = nil
      best_layer = nil
      shared = false
      candidates.each do |window, box, layer|
        next unless tap.within?(box)
        order = best_layer.nil? ? 1 : (layer <=> best_layer)
        if order > 0
          best = window
          best_layer = layer
          shared = false
        elsif order == 0
          shared = true
        end
      end
      tap.winner = shared ? nil : best
      tap.winner_known = true
      tap.winner
    end

    def self.consider(window)
      return if Touch.modal_blocks?
      return unless Shape.selectable?(window)
      Touch.current.each do |tap|
        next if tap.owner
        next unless winner(tap).equal?(window)
        index = Shape.entry_under(window, tap)
        next if index.nil?
        choose(window, tap, index)
        break
      end
    rescue StandardError => error
      Fgp2InputLayer.trouble('selectable', error)
    end

    def self.choose(window, tap, index)
      before = window.index
      window.index = index
      Fgp2InputLayer.cursor_sound if before != index
      Touch.claim(tap, 'selectable', window, index)
      Touch.arm(tap, Fgp2InputLayer.confirm_button)
    end
  end

  # Public entry point for game classes defined after this postload (for
  # example by loose-script loaders): makes +klass+ touch-selectable.
  def self.register_selectable_class(klass)
    Windows.register(klass)
  end

  #----------------------------------------------------------------------------
  # Messages: while a message is displayed its window is the modal context
  #----------------------------------------------------------------------------
  module Messages
    def self.names
      [:pbMessageDisplay, :pbMessageWaitForInput]
    end

    def self.scope_method(owner, name, purpose)
      Hooks.around(owner, name, purpose) do |receiver, args, block, hidden|
        Touch.within_modal(args[0]) do
          receiver.__send__(hidden, *args, &block)
        end
      end
    end

    def self.install
      wrapped = []
      kernel_meta = class << Kernel; self; end
      names.each do |name|
        if kernel_meta.method_defined?(name)
          scope_method(kernel_meta, name, 'message_kernel')
          wrapped << 'Kernel.' + name.to_s
        end
        if Object.private_method_defined?(name) ||
           Object.method_defined?(name) ||
           Object.protected_method_defined?(name)
          scope_method(Object, name, 'message_object')
          wrapped << name.to_s
        end
      end
      klass = Fgp2InputLayer.own_const(Object, :Window_Message)
      if klass.is_a?(Class) && klass.method_defined?(:update)
        Hooks.around(klass, :update, 'message_window') do |win, args, block, hidden|
          Touch.within_modal(win) { win.__send__(hidden, *args, &block) }
        end
        wrapped << 'Window_Message#update'
      end
      wrapped
    end
  end

  #----------------------------------------------------------------------------
  # Routing: the public Input API answers from the engine snapshot
  #----------------------------------------------------------------------------
  module Routing
    @mode ||= nil

    class << self
      attr_reader :mode
    end

    # Public name => engine function that answers it unchanged.
    def self.same_answers(realidea)
      pairs = [[:press?, :engine_press?], [:repeat?, :engine_repeat?],
               [:pressex?, :engine_pressex?],
               [:triggerex?, :engine_triggerex?],
               [:repeatex?, :engine_repeatex?]]
      if realidea
        pairs << [:releaseex?, :engine_releaseex?]
        pairs << [:repeatcount, :engine_repeatcount]
      end
      pairs
    end

    def self.needed(realidea)
      names = same_answers(realidea).map { |pair| pair[1] }
      names + [:engine_update, :engine_trigger?, :engine_dir4, :engine_dir8,
               :engine_skip_next_update, :engine_fast_forward?]
    end

    # Full routing (Essentials games and profiled launches).
    def self.install_full(realidea, touch)
      missing = needed(realidea).reject { |name| Input.respond_to?(name) }
      unless missing.empty?
        Fgp2InputLayer.say(NOTE_TAG + 'native input routing skipped; ' \
                           'engine lacks ' + missing.join(', '))
        return false
      end
      @touch = touch
      @realidea = realidea
      meta = class << Input; self; end
      same_answers(realidea).each do |public_name, engine_name|
        meta.send(:alias_method, public_name, engine_name)
      end
      OwnUpdate.adopt(Hooks.stash(meta, :update, 'own_update'))
      class << Input
        def update
          Fgp2InputLayer::Routing.update
        end

        def trigger?(button)
          engine_trigger?(button) || Fgp2InputLayer::Touch.token?(button) ||
            Fgp2InputLayer::OwnUpdate.pressing?(button)
        end

        # Essentials 21 passes a flag to dir4; extra arguments are ignored.
        def dir4(*ignored)
          engine_dir4
        end

        def dir8(*ignored)
          engine_dir8
        end

        # Declared by Essentials' Ruby Input module; the engine keeps state.
        def updateKeyState(*ignored)
          nil
        end
      end
      unless realidea
        class << Input
          def repeatcount(*ignored)
            0
          end
        end
      end
      @mode = :full
      @routed_update = Input.method(:update)
      true
    end

    # A game that loads its scripts after the engine postloads (see
    # LateBoot) defines its own Input module afterwards, replacing the
    # routed methods.
    def self.overridden?
      @routed_update.nil? || Input.method(:update) != @routed_update
    rescue StandardError
      false
    end

    # Newer Essentials run their plugins after this file, and one of them may
    # define Input.update again, on top of this one or in its place. Only
    # update is taken back; the rest of the plugin stays as it is.
    def self.join_plugins
      return false unless @mode == :full && overridden?
      meta = class << Input; self; end
      # A prepended update already runs before this one.
      return false unless Input.method(:update).owner == meta
      OwnUpdate.adopt(Hooks.stash(meta, :update, 'own_update'))
      class << Input
        def update
          Fgp2InputLayer::Routing.update
        end
      end
      @routed_update = Input.method(:update)
      true
    end

    def self.update
      # Called from the game's own update, which chains onto this one: the keys
      # of this frame are already read, and what the game did before goes on.
      if Input.engine_skip_next_update(false)
        OwnUpdate.run_earlier
        return nil
      end
      Input.engine_update
      Touch.refresh if @touch
      OwnUpdate.run
      nil
    end

    # Touch only: plain RGSS keeps its Input; update and trigger? learn taps.
    def self.install_touch_only
      meta = class << Input; self; end
      return false unless Input.respond_to?(:engine_pointer_events)
      return false unless meta.method_defined?(:update) &&
                          meta.method_defined?(:trigger?)
      unless meta.method_defined?(:fgp2_untouched_update)
        class << Input
          alias_method :fgp2_untouched_update, :update
          alias_method :fgp2_untouched_trigger?, :trigger?

          def update
            result = fgp2_untouched_update
            Fgp2InputLayer::Touch.refresh
            result
          end

          def trigger?(button)
            fgp2_untouched_trigger?(button) ||
              Fgp2InputLayer::Touch.token?(button)
          end
        end
      end
      @mode = :touch_only
      true
    end

    def self.install(essentials, realidea, touch)
      if @mode == :full
        install_full(@realidea, @touch) if overridden?
        return @mode
      end
      return @mode if @mode
      return nil unless defined?(Input)
      return @mode if essentials && install_full(realidea, touch)
      touch ? (install_touch_only && @mode) : nil
    end
  end

  #----------------------------------------------------------------------------
  # Own update: what the game itself does in Input.update
  #----------------------------------------------------------------------------
  # Fangames hang their own keys from Input.update: F8 to capture the screen,
  # ALT for their turbo, their mouse. That chain runs once per frame, after the
  # engine has read the keys; the engine call at its end is skipped, and an old
  # Win32 poller there changes nothing (updateKeyState is replaced above).
  #
  # The game's turbo and FGplay's fast-forward never add up: while the
  # fast-forward is on, the game's goes back to its normal speed.
  module OwnUpdate
    unless instance_variable_defined?(:@tries_defined)
      # More speeds than any known turbo has.
      TURBO_TRIES = 8
      @tries_defined = true
    end

    # The last one is the update of the game. The ones before it only run when
    # the last one calls them, as they did before it came.
    def self.adopt(name)
      (@names ||= []).push(name)
    end

    # The key the layer itself is pressing for the game, if any. What the
    # game asks for in its own update also tells which key its turbo has.
    def self.pressing?(button)
      (@asked ||= {})[button] = true if @calling
      !@pressed.nil? && button == @pressed
    end

    # ALT, or the spare key of the newer Essentials when the game has never
    # looked at ALT.
    def self.turbo_key
      alt = Fgp2InputLayer.button(:ALT, 23)
      return alt if @asked.nil? || @asked[alt]
      [:AUX1, :AUX2].each do |name|
        key = Fgp2InputLayer.button(name, nil)
        return key if !key.nil? && @asked[key]
      end
      alt
    end

    def self.run
      before = Graphics.frame_rate
      call
      rate = Graphics.frame_rate
      if rate > before
        @normal_rate ||= before
      elsif @normal_rate && rate <= @normal_rate
        @normal_rate = nil
      end
      if Input.engine_fast_forward?
        stop_turbo
      else
        @stopped = nil
      end
      # Some games run at a fixed rate; their own turbo has to win over it.
      Graphics.engine_own_turbo(!@normal_rate.nil? && Graphics.frame_rate > @normal_rate)
    rescue StandardError => error
      Fgp2InputLayer.trouble('game_input_update', error)
    end

    def self.call
      @calling = true
      run_level(@names.length - 1)
    ensure
      @calling = false
    end

    def self.run_earlier
      run_level(@level - 1) if @level && @level > 0
    end

    def self.run_level(level)
      outer = @level
      @level = level
      Input.engine_skip_next_update(true)
      Input.__send__(@names[level])
    ensure
      @level = outer
      Input.engine_skip_next_update(false)
    end

    # These games multiply the time by their speed, so a lower speed sends
    # their clock back and a scene that is waiting would wait for minutes.
    # The clock goes on from where it was.
    def self.clock
      System.uptime if defined?(System) && System.respond_to?(:uptime)
    end

    def self.clock_shift
      @clock_shift || 0
    end

    def self.keep_clock(before)
      return if before.nil?
      missing = before - clock
      return unless missing > 0.001
      @clock_shift = clock_shift + missing
      return if clock > before - 0.001
      # Not carried yet, or the game has defined its clock again.
      @clock_shift = missing
      own = System.method(:uptime)
      layer = self
      (class << System; self; end).__send__(:define_method, :uptime) do
        own.call + layer.clock_shift
      end
    end

    # A turbo that was already on when the fast-forward started. Turbos that
    # raise the frame rate stop with it; the ones that keep a speed number
    # also keep a clock of their own, so only the game can lower it safely:
    # its key is pressed until it is back at the first speed.
    def self.stop_turbo
      Graphics.frame_rate = @normal_rate if @normal_rate
      return unless $GameSpeed.is_a?(Integer) && $GameSpeed > 0
      return if @stopped == $GameSpeed
      time = clock
      key = turbo_key
      TURBO_TRIES.times do
        @pressed = key
        call
        break unless $GameSpeed > 0
      end
      keep_clock(time)
      # When the game does not allow it now, do not insist every frame.
      @stopped = $GameSpeed
    ensure
      @pressed = nil
    end
  end

  #----------------------------------------------------------------------------
  # Pokemon Realidea: certified scenes and the game's own mouse
  #----------------------------------------------------------------------------
  # Each adapter needs the profile, the matching environment confirmation,
  # the source marker the engine appends to the certified script and the
  # method shapes it was written for.
  module Realidea
    def self.plans
      [
        ['load_panel', :RPGMR_REALIDEA_PSCREEN_LOAD_SHA256_V1,
         'f5d007d053f85c76d04969dac3575589bb2bf9ccc17fad181efcb56a252da24d',
         :PokemonLoadScene, [[:pbUpdate, 0], [:pbChoose, 1]], :pbUpdate],
        ['modular_menu', :RPGMR_REALIDEA_MODULAR_MENU_SHA256_V1,
         'f66917088bfe7fab347a9306f46f5148e46d73585fc4176856e4b0aacc66a038',
         :PokemonMenu_Scene, [[:update, 0], [:pbStartScene, 0]], :update],
        ['bag_pocket', :RPGMR_REALIDEA_PSCREEN_BAG_SHA256_V1,
         'a2082a90f6da87cc7f699bffdf3325c766407fa9ef940022b3f021432495fa31',
         :PokemonBag_Scene, [[:update, 0], [:pbChooseItem, -1]], :update],
        ['game_mouse', :RPGMR_REALIDEA_RATON_SHA256_V1,
         '7d75e2b7749780f5f933e3e71ca495073a37e310c898022c9421001c92f07383',
         :Game_Mouse, [[:click?, -1]], :click?]
      ]
    end

    def self.confirmed?
      ENV['MKXPZ_CERTIFIED_RUNTIME_PROFILE'].to_s.strip == 'pokemon_realidea'
    end

    def self.shaped?(klass, shapes)
      shapes.all? do |name, arity|
        (klass.method_defined?(name) || klass.private_method_defined?(name)) &&
          klass.instance_method(name).arity == arity
      end
    end

    def self.install
      done = []
      plans.each do |label, marker, digest, class_name, shapes, hooked|
        break unless confirmed?
        next unless Fgp2InputLayer.own_const(Object, marker).to_s == digest
        klass = Fgp2InputLayer.own_const(Object, class_name)
        next unless klass.is_a?(Class) && shaped?(klass, shapes)
        handler = ('after_' + label).to_sym
        adapter = self
        Hooks.after(klass, hooked, 'realidea_' + label) do |owner, result, args|
          adapter.__send__(handler, owner, result, args)
        end
        done << label
      end
      if done.length < plans.length
        Fgp2InputLayer.say(NOTE_TAG + 'realidea touch adapters installed: ' +
                           (done.empty? ? 'none' : done.join(',')))
      end
      done
    end

    def self.sprites_of(scene)
      sprites = scene.instance_variable_get(:@sprites)
      sprites.respond_to?(:[]) ? sprites : nil
    end

    def self.refresh_panel(panel)
      if panel.respond_to?(:pbRefresh)
        panel.pbRefresh
      elsif panel.respond_to?(:refresh)
        panel.refresh
      end
    end

    # Load screen: each command is a panel sprite; the hidden command
    # window keeps the index the scene reads.
    def self.after_load_panel(scene, result, args)
      return result if Touch.idle?
      sprites = sprites_of(scene)
      commands = scene.instance_variable_get(:@commands)
      return result if sprites.nil? || !commands.respond_to?(:length)
      chooser = sprites['cmdwindow']
      return result if chooser.nil?
      Touch.current.each do |tap|
        next if tap.owner
        commands.length.times do |i|
          panel = sprites['panel' + i.to_s]
          next if panel.nil?
          tall = panel.instance_variable_get(:@isContinue) ? 222 : 46
          box = Shape.object_box(panel, tall)
          next unless box && tap.within?(box)
          before = chooser.index
          chooser.index = i
          if before != i
            old = sprites['panel' + before.to_s]
            if old
              old.selected = false
              refresh_panel(old)
            end
          end
          panel.selected = true
          refresh_panel(panel)
          Touch.claim(tap, 'realidea_load_panel', panel, i)
          Touch.arm(tap, Fgp2InputLayer.confirm_button)
          return result
        end
      end
      result
    rescue StandardError => error
      Fgp2InputLayer.trouble('realidea_load_panel', error)
      result
    end

    # Pause menu: one sprite per entry, keyed by the entry's position.
    def self.after_modular_menu(scene, result, args)
      return result if Touch.idle?
      sprites = sprites_of(scene)
      entries = scene.respond_to?(:entries) ? scene.entries : nil
      return result if sprites.nil? || !entries.respond_to?(:length)
      Touch.current.each do |tap|
        next if tap.owner
        entries.length.times do |i|
          box = Shape.object_box(sprites[i.to_s])
          next unless box && tap.within?(box)
          scene.index = i
          memory = $PokemonTemp
          memory.menuLastChoice = i if memory && memory.respond_to?(:menuLastChoice=)
          Touch.claim(tap, 'realidea_modular_menu', sprites[i.to_s], i)
          Touch.arm(tap, Fgp2InputLayer.confirm_button)
          return result
        end
      end
      result
    rescue StandardError => error
      Fgp2InputLayer.trouble('realidea_modular_menu', error)
      result
    end

    # Bag: the pocket arrows act as LEFT / RIGHT, never as a confirmation.
    def self.after_bag_pocket(scene, result, args)
      return result if Touch.idle?
      sprites = sprites_of(scene)
      return result if sprites.nil?
      list = sprites['itemwindow']
      return result if list.nil? || (list.respond_to?(:active) && !list.active)
      arrows = [['leftarrow', Fgp2InputLayer.button(:LEFT, 4)],
                ['rightarrow', Fgp2InputLayer.button(:RIGHT, 6)]]
      Touch.current.each do |tap|
        next if tap.owner
        arrows.each do |key, direction|
          box = Shape.object_box(sprites[key])
          next unless box && tap.within?(box)
          Touch.claim(tap, 'realidea_bag_pocket', sprites[key], -1)
          Touch.arm(tap, direction)
          return result
        end
      end
      result
    rescue StandardError => error
      Fgp2InputLayer.trouble('realidea_bag_pocket', error)
      result
    end

    # The game's mouse sees the same touch as a left click. Only the newest
    # tap (this frame or the one before) at the very same position counts:
    # a tap already delivered by an adapter silences the click, a token not
    # yet delivered is withdrawn in favour of the click, and a free tap is
    # taken by the mouse so no adapter acts on it.
    def self.after_game_mouse(mouse, result, args)
      return result unless result
      button = args[1]
      return result unless button.nil? || button == 0
      return result unless mouse.respond_to?(:x) && mouse.respond_to?(:y)
      target = args[0]
      unless target.nil?
        return result unless mouse.respond_to?(:over?) &&
                             mouse.over?(target, args[2], args[3])
      end
      tap = Touch.latest_tap
      return result if tap.nil? || tap.mouse
      return result unless tap.x.to_i == mouse.x.to_i &&
                           tap.y.to_i == mouse.y.to_i
      if tap.owner && tap.delivered
        note_mouse(tap, true)
        return false
      end
      if Touch.disarm(tap)
        tap.mouse = true
        note_mouse(tap, false)
        return result
      end
      if tap.owner.nil?
        Touch.claim(tap, 'realidea_game_mouse', mouse, -1)
        tap.mouse = true
        note_mouse(tap, false)
      end
      result
    rescue StandardError => error
      Fgp2InputLayer.trouble('realidea_game_mouse', error)
      result
    end

    def self.note_mouse(tap, suppressed)
      Fgp2InputLayer.say(TOUCH_TAG + 'sequence=' + tap.sequence +
                         ' phase=ended rgss=(' + tap.x.to_s + ',' +
                         tap.y.to_s + ') adapter=realidea_game_mouse ' \
                         'deduplicated=true suppressed=' +
                         (suppressed ? 'true' : 'false'))
    end
  end

  #----------------------------------------------------------------------------
  # Text entry: Backspace in Essentials keyboard text windows
  #----------------------------------------------------------------------------
  # The engine reports a held key through repeatex? only after the repeat
  # delay, so a short Backspace from the iOS keyboard never reached windows
  # that erase on repeatex?. A trigger now erases one character directly.
  module TextEntry
    def self.install
      klass = Fgp2InputLayer.own_const(Object, :Window_TextEntry_Keyboard)
      return false unless klass.is_a?(Class) && klass.method_defined?(:update)
      Hooks.around(klass, :update, 'backspace') do |win, args, block, hidden|
        if TextEntry.erase?(win)
          win.delete
          nil
        else
          win.__send__(hidden, *args, &block)
        end
      end
    end

    def self.erase?(win)
      return false if win.respond_to?(:active) && !win.active
      helper = win.instance_variable_get(:@helper)
      return false if helper.nil? || !helper.respond_to?(:cursor)
      return false unless helper.cursor.to_i > 0
      (Input.triggerex?(:BACKSPACE) rescue false) ? true : false
    rescue StandardError
      false
    end
  end

  #----------------------------------------------------------------------------
  # Pokemon Anil: clock, Windows updater bridge and running pace
  #----------------------------------------------------------------------------
  module Anil
    unless instance_variable_defined?(:@pace_defined)
      RUN_SPEED = 4.0
      RUN_STEP_TIME = 0.125
      @pace_defined = true
    end

    def self.set_clock
      return false unless defined?(Graphics) && Graphics.respond_to?(:frame_rate=)
      Graphics.frame_rate = 60
      true
    end

    #--- updater bridge --------------------------------------------------------
    # Anil's update plugin launches a Windows program. On iPhone/iPad the
    # player is told how updates work here and the game gets an inert reply.

    def self.updater_tail
      '/poke_updater/poke_updater.exe'
    end

    # True only for the updater path itself: "./poke_updater/..." or an
    # absolute path ending in it, optionally quoted, with no shell syntax.
    def self.updater_command?(command)
      text = command.to_s.strip.tr('\\', '/').downcase
      quote = nil
      first = text[0, 1]
      if text.length >= 2 && (first == '"' || first == "'") &&
         text[-1, 1] == first
        quote = first
        text = text[1, text.length - 2].strip
      end
      return true if text == '.' + updater_tail
      return false unless text[0, 1] == '/'
      tail = updater_tail
      return false unless text.length >= tail.length &&
                          text[text.length - tail.length, tail.length] == tail
      return false if text =~ /[|&;<>$()*?\[\]{}`]/
      if quote
        return false if text.include?(quote)
      elsif text =~ /[\s"']/
        return false
      end
      true
    rescue StandardError
      false
    end

    def self.notice
      "El actualizador de Pokémon Añil es un programa para Windows y " \
        "no se puede abrir en un iPhone ni en un iPad.\n\n" \
        "Para actualizar: sal de la partida, descarga la nueva versión " \
        "oficial del juego, guárdala en Archivos y elige Importar en " \
        "FGplay. La app actualizará la misma ficha del juego y mantendrá " \
        "tus partidas, la carátula y los ajustes."
    end

    def self.answer_updater_request
      Fgp2InputLayer.say('RGSS Ruby telemetry: host_update_request ' \
                         'game=pokemon_anil platform=ios')
      Kernel.msgbox(notice) if Kernel.respond_to?(:msgbox)
    rescue StandardError
      nil
    end

    # An already finished, empty process stream.
    def self.empty_stream(block)
      reader = begin
                 pair = IO.pipe
                 pair[1].close
                 pair[0]
               rescue StandardError
                 File.open('/dev/null', 'r')
               end
      return reader if block.nil?
      begin
        block.call(reader)
      ensure
        reader.close unless reader.closed?
      end
    end

    def self.install_updater_bridge
      io_meta = class << IO; self; end
      Hooks.around(io_meta, :popen, 'anil_popen') do |io, args, block, hidden|
        if Anil.updater_command?(args[0])
          Anil.answer_updater_request
          Anil.empty_stream(block)
        else
          io.__send__(hidden, *args, &block)
        end
      end
      system_hook = proc do |receiver, args, block, hidden|
        if Anil.updater_command?(args[0])
          Anil.answer_updater_request
          true
        else
          receiver.__send__(hidden, *args, &block)
        end
      end
      Hooks.around(Kernel, :system, 'anil_system', &system_hook)
      kernel_meta = class << Kernel; self; end
      Hooks.around(kernel_meta, :system, 'anil_system_function', &system_hook)
      true
    end

    #--- running pace ------------------------------------------------------------
    # Running on foot is held at 8 tiles per second (one tile per 0.125 s),
    # the same values the Mac player uses.

    def self.vehicle_flags
      # $PokemonGlobal flags that mean the player is not on foot (any order).
      [:ascending_lavafall, :ascending_waterfall, :bicycle, :crossing_lavaswirl,
       :crossing_whirlpool, :descending_lavafall, :descending_waterfall, :diving,
       :lavasurfing, :lifting, :rockclimb, :surfing]
    end

    def self.on_foot?
      global = $PokemonGlobal
      return true if global.nil?
      vehicle_flags.each do |flag|
        return false if global.respond_to?(flag) && global.__send__(flag)
      end
      true
    end

    def self.after_movement(player, type)
      return unless type.to_s == 'running'
      return unless player.equal?($game_player)
      return if player.instance_variable_get(:@move_route_forcing)
      return unless on_foot?
      before = player.instance_variable_get(:@move_speed)
      player.move_speed = RUN_SPEED if player.respond_to?(:move_speed=)
      player.instance_variable_set(:@move_speed, RUN_SPEED)
      player.instance_variable_set(:@move_time, RUN_STEP_TIME)
      unless @paced_once
        @paced_once = true
        Fgp2InputLayer.say(NOTE_TAG + 'anil running pace applied speed ' +
                           before.inspect + ' -> ' + RUN_SPEED.to_s +
                           ' step_time=' + RUN_STEP_TIME.to_s)
      end
    rescue StandardError => error
      Fgp2InputLayer.trouble('anil_running_pace', error)
    end

    # Prepended to Game_Player so it runs right after whichever
    # set_movement_type is current, even one a plugin defines later.
    module RunPace
      def set_movement_type(*args, &block)
        outcome = super
        Fgp2InputLayer::Anil.after_movement(self, args[0])
        outcome
      end
    end

    def self.install_run_pace
      player = Fgp2InputLayer.own_const(Object, :Game_Player)
      return false unless player.is_a?(Class)
      return false unless player.method_defined?(:set_movement_type) ||
                          player.private_method_defined?(:set_movement_type)
      return false unless player.respond_to?(:prepend, true)
      return true if player.ancestors.include?(RunPace)
      player.send(:prepend, RunPace)
      unless @install_noted
        @install_noted = true
        Fgp2InputLayer.say(NOTE_TAG + 'anil running pace hooked into ' \
                           'Game_Player#set_movement_type')
      end
      true
    end
  end

  #----------------------------------------------------------------------------
  # Late start-up: games that load Data/Scripts/*.rb from one section
  #----------------------------------------------------------------------------
  # Such a game defines its classes, and its own Input module, after this file
  # ran. Graphics.update boots the layer again on the first frame the game
  # draws once its scripts exist, and once more a little later. Every step is
  # idempotent; afterwards the wrapper only checks a flag.
  #
  # Newer Essentials have their classes already, but their plugins load later:
  # there only Input.update is taken back.
  module LateBoot
    unless instance_variable_defined?(:@frames_defined)
      AGAIN_AT = 120
      @frames_defined = true
    end

    def self.arm
      return false if @ticking || !defined?(Graphics)
      plugins = defined?(Game_Temp) ? true : false
      return false if plugins ? !defined?(PluginManager) : @armed
      meta = class << Graphics; self; end
      return false unless meta.method_defined?(:update)
      @plugins = plugins
      @frames = 0
      @done = false
      return true if @armed
      @armed = true
      meta.send(:alias_method, :fgp2_before_late_boot_update, :update)
      meta.send(:define_method, :update) do |*args|
        Fgp2InputLayer::LateBoot.tick unless Fgp2InputLayer::LateBoot.done?
        fgp2_before_late_boot_update(*args)
      end
      Fgp2InputLayer.say(NOTE_TAG + 'game ' +
                         (plugins ? 'plugins' : 'scripts') + ' load later; ' \
                         'the layer installs again on the first frame')
      true
    end

    def self.done?
      @done == true
    end

    def self.tick
      return unless defined?(Game_Temp)
      @frames += 1
      install_again if @frames == 1 || @frames == AGAIN_AT
      @done = true if @frames >= AGAIN_AT
    rescue StandardError => error
      @done = true
      Fgp2InputLayer.trouble('late_boot', error)
    end

    def self.install_again
      @ticking = true
      if @plugins
        return unless Routing.join_plugins
      else
        Fgp2InputLayer.boot
      end
      Fgp2InputLayer.say(NOTE_TAG + 'layer installed again after the game ' +
                         (@plugins ? 'plugins' : 'scripts') +
                         ' loaded (frame ' + @frames.to_s + ')')
    ensure
      @ticking = false
    end
  end

  #----------------------------------------------------------------------------
  # Start-up
  #----------------------------------------------------------------------------
  def self.boot
    @profile = read_profile
    essentials = !$PokemonSystem.nil? || !@profile.empty?
    realidea = @profile == 'pokemon_realidea'
    touch = defined?(Input) && Input.respond_to?(:engine_pointer_events) ? true : false

    attempt('input routing') { Routing.install(essentials, realidea, touch) }
    if touch
      attempt('touch: selectable windows') { Windows.install_defaults }
      attempt('touch: message windows') { Messages.install }
    end
    attempt('touch: realidea scenes') { Realidea.install } if realidea
    attempt('text entry backspace') { TextEntry.install } if essentials
    if @profile == 'pokemon_anil'
      attempt('anil clock') { Anil.set_clock }
      attempt('anil updater bridge') { Anil.install_updater_bridge }
      attempt('anil running pace') { Anil.install_run_pace }
    end
    attempt('late start-up') { LateBoot.arm }
    nil
  end
end

Fgp2InputLayer.boot
