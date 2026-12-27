# encoding: UTF-8
# Test-only window/Input doubles. Loads the unmodified production adapter.
$KCODE = 'UTF8' if RUBY_VERSION < '1.9'
require 'jcode' if RUBY_VERSION < '1.9'
$assertions = 0
def check(value, message)
  $assertions += 1
  raise message unless value
end

module Input
  class << self
    attr_reader :writes, :reads
    attr_accessor :pending, :keys
    def reset
      @writes = []; @reads = 0; @pending = ''; @keys = {}; @text_input = false
    end
    def text_input=(value)
      @writes << value; @text_input = value
    end
    def text_input; @text_input; end
    def gets
      @reads += 1; value = @pending; @pending = ''; value
    end
    def repeatex?(code); !!@keys[code]; end
    def triggerex?(code); !!@keys[code]; end
  end
end
Input.reset

source, scenario = ARGV
raise 'usage: cases.rb PRODUCTION_ADAPTER SCENARIO' unless source && scenario
if scenario == 'no-class'
  load source
  check(!defined?(Window_TextEntry_Keyboard), 'loading creates a game class')
  check(Input.writes.empty? && Input.reads == 0, 'loading without window touches Input')
  check(defined?(RunnerRuby18TextInputCompat), 'adapter was not loaded')
  puts "PASS #{scenario} assertions=#{$assertions} ruby=#{RUBY_VERSION}"
  exit
end

class FixtureHandle
  def call(*args); raise 'desktop keyboard polling must be bypassed'; end
end
class FixtureCursor
  attr_accessor :cursor
  def initialize; @cursor = 0; end
end
class Window_TextEntry_Keyboard
  attr_accessor :active, :limit
  attr_reader :refreshes, :original_updates, :disposals, :insertions
  def initialize(kind)
    @kind = kind; @active = true; @limit = 10; @chars = []
    @helper = FixtureCursor.new; @frame = 0; @refreshes = 0
    @original_updates = 0; @disposals = 0; @insertions = []
    Input.text_input = true if kind == :modern
  end
  def text; @chars.join; end
  def cursor; @helper.cursor; end
  def refresh; @refreshes += 1; end
  def insert(char)
    return if @chars.length >= @limit
    @chars.insert(@helper.cursor, char); @helper.cursor += 1
    @insertions << char; refresh
  end
  def delete
    return unless @helper.cursor > 0
    @helper.cursor -= 1; @chars.delete_at(@helper.cursor); refresh
  end
  def deleteAtCursor
    return unless @helper.cursor < @chars.length
    @chars.delete_at(@helper.cursor); refresh
  end
  def update(*args)
    @original_updates += 1
    return unless active
    if @kind == :modern
      Input.gets.scan(/./m).each { |char| insert(char) }
    elsif !@getKeyboardState
      @getKeyboardState = FixtureHandle.new
      @toUnicode = FixtureHandle.new unless @kind == :partial
    else
      @getKeyboardState.call # proves that the adapter suppresses desktop polling
    end
  end
  def dispose
    @disposals += 1
    raise 'fixture dispose failure' if @kind == :dispose_error
  end
end
load source
load source # idempotent aliases; never wrap twice

case scenario
when 'legacy'
  w = Window_TextEntry_Keyboard.new(:legacy)
  w.update
  check(Input.writes == [true], 'first legacy update did not enable exactly once')
  check(Input.reads == 0 && w.original_updates == 1, 'first discovery consumed text')
  Input.pending = "ñá\r\n\b\e"
  w.update
  check(w.text == 'ñá' && w.insertions == ['ñ', 'á'], 'Unicode duplicated or controls inserted')
  check(Input.reads == 1 && w.original_updates == 1, 'legacy has a second consumer/poller')
  check(w.cursor == 2 && w.refreshes == 2, 'Unicode cursor or redundant refresh')
  Input.keys = {0x08 => true}; w.update; Input.keys = {}
  check(w.text == 'ñ' && w.cursor == 1, 'backspace removed bytes instead of one character')
  w.limit = 2; Input.pending = 'áé'; w.update
  check(w.text == 'ñá' && w.cursor == 2, 'length limit not preserved')
  Input.keys = {0x25 => true}; w.update; Input.keys = {}
  check(w.cursor == 1, 'left navigation lost')
  Input.keys = {0x2E => true}; w.update; Input.keys = {}
  check(w.text == 'ñ' && w.cursor == 1, 'delete-at-cursor lost')
  w.dispose; w.dispose
  check(Input.writes == [true, false], 'dispose duplicated or missed intent release')
when 'modern'
  w = Window_TextEntry_Keyboard.new(:modern)
  Input.pending = 'ñá'; w.update
  check(w.text == 'ñá' && Input.reads == 1, 'modern consumer was duplicated')
  check(w.original_updates == 1, 'modern update was suppressed')
  w.active = false; w.update; w.dispose
  check(Input.writes == [true] && Input.text_input, 'adapter disabled modern-owned text input')
when 'owners'
  a = Window_TextEntry_Keyboard.new(:legacy); b = Window_TextEntry_Keyboard.new(:legacy)
  a.update; b.update
  check(Input.writes == [true], 'second legacy owner duplicated enable')
  a.dispose
  check(Input.text_input && Input.writes == [true], 'disposing one owner disabled another')
  Input.pending = 'á'; b.update
  check(b.text == 'á' && Input.reads == 1, 'remaining owner lost consumption')
  b.dispose
  check(Input.writes == [true, false], 'last owner did not release input')
when 'inactive'
  a = Window_TextEntry_Keyboard.new(:legacy); b = Window_TextEntry_Keyboard.new(:legacy)
  a.update; b.update; a.active = false; Input.pending = 'ñ'
  a.update
  check(Input.text_input && Input.writes == [true], 'inactive owner cleared another intent')
  check(Input.reads == 0 && Input.pending == 'ñ', 'inactive owner consumed another stream')
  b.update
  check(b.text == 'ñ', 'active owner did not receive pending text')
  b.dispose
  check(Input.writes == [true, false], 'inactive owner leaked its ownership')
when 'dispose-error'
  w = Window_TextEntry_Keyboard.new(:dispose_error); w.update
  begin
    w.dispose
    raise 'dispose error was swallowed'
  rescue RuntimeError => error
    check(error.message == 'fixture dispose failure', 'wrong dispose failure')
  end
  check(Input.writes == [true, false], 'exceptional disposal leaked intent')
when 'partial'
  w = Window_TextEntry_Keyboard.new(:partial); w.update
  check(Input.writes.empty?, 'one Win32 handle admitted an incomplete legacy capability')
  check(Input.reads == 0 && w.original_updates == 1, 'partial capability installed a consumer')
else
  raise "unknown scenario: #{scenario}"
end
puts "PASS #{scenario} assertions=#{$assertions} ruby=#{RUBY_VERSION}"
