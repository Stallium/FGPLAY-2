# frozen_string_literal: true

# Behaviour test of the keyboard text adapter, which lives in
# scripts/postload/text_input_compat.rb (it used to be cut out of
# pokemon_input.rb; that file no longer contains it). The postload is
# loaded whole: without Window_TextEntry_Keyboard it only defines its
# adapter module, which this test drives directly.
TEXT_INPUT_POSTLOAD = File.expand_path(
  "../scripts/postload/text_input_compat.rb", __dir__
)

module Input
  class << self
    attr_accessor :text_input, :pending_text, :triggered, :repeated
  end

  self.text_input = false
  self.pending_text = ""
  self.triggered = {}
  self.repeated = {}

  def self.gets
    value = pending_text
    self.pending_text = ""
    value
  end

  def self.triggerex?(code)
    !!triggered[code]
  end

  def self.repeatex?(code)
    !!repeated[code]
  end
end

load TEXT_INPUT_POSTLOAD

Helper = Struct.new(:cursor)

class TextWindowFixture
  attr_accessor :active, :text
  attr_reader :events, :delete_count, :delete_at_cursor_count

  def initialize(text = "abc", frame = 0)
    @active = true
    @text = text.dup
    @frame = frame
    @helper = Helper.new(text.length)
    @events = []
    @delete_count = 0
    @delete_at_cursor_count = 0
  end

  def insert(character)
    @events << [:insert, character]
    @text.insert(@helper.cursor, character)
    @helper.cursor += 1
  end

  def delete
    @events << :delete
    @delete_count += 1
    return if @helper.cursor <= 0

    @text.slice!(@helper.cursor - 1)
    @helper.cursor -= 1
  end

  def deleteAtCursor
    @events << :delete_at_cursor
    @delete_at_cursor_count += 1
    @text.slice!(@helper.cursor) if @helper.cursor < @text.length
  end

  def refresh
    @events << :refresh
  end
end

def require_contract(condition, message)
  return if condition

  abort "FAIL: #{message}"
end

owner_one = Object.new
owner_two = Object.new
RunnerRuby18TextInputCompat.enable_text_input(owner_one)
RunnerRuby18TextInputCompat.enable_text_input(owner_two)
require_contract(Input.text_input, "first owner did not open text input")
RunnerRuby18TextInputCompat.disable_text_input(owner_one)
require_contract(Input.text_input, "one owner closed another owner's session")

window = TextWindowFixture.new
Input.triggered = { 0x08 => true }
Input.repeated = {}
RunnerRuby18TextInputCompat.update_native_window(window)
require_contract(window.delete_count == 1, "short Backspace was lost")

Input.triggered = {}
RunnerRuby18TextInputCompat.update_native_window(window)
require_contract(window.delete_count == 1, "short Backspace was duplicated")

Input.repeated = { 0x08 => true }
3.times { RunnerRuby18TextInputCompat.update_native_window(window) }
require_contract(window.delete_count == 4, "held Backspace did not repeat once per frame")

Input.repeated = {}
Input.triggered = { 0x2E => true }
RunnerRuby18TextInputCompat.update_native_window(window)
require_contract(
  window.delete_at_cursor_count == 1,
  "short Delete was lost"
)

cursor = window.instance_variable_get(:@helper)
window.text = "abc"
cursor.cursor = 3
{ 0x25 => 2, 0x27 => 3, 0x24 => 0, 0x23 => 3 }.each do |code, expected|
  Input.triggered = { code => true }
  RunnerRuby18TextInputCompat.update_native_window(window)
  Input.triggered = {}
  RunnerRuby18TextInputCompat.update_native_window(window)
  require_contract(cursor.cursor == expected, "short cursor key #{code.to_s(16)} was lost or doubled")
end

text_window = TextWindowFixture.new("ab", 9)
Input.triggered = {}
Input.pending_text = "é"
RunnerRuby18TextInputCompat.update_native_window(text_window)
require_contract(
  text_window.events == [[:insert, "é"]],
  "first character waited for or duplicated cursor refresh: " \
  "#{text_window.events.inspect}"
)

RunnerRuby18TextInputCompat.disable_text_input(owner_two)
require_contract(!Input.text_input, "last owner did not close text input")

puts "OK: test_mobile_text_input.rb passed"
