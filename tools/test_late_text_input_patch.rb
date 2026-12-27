# Behaviour test of scripts/postload/text_input_compat.rb on a game that
# loads its scripts after the postload (one section that evaluates every
# Data/Scripts/*.rb file, like Pokemon Edicion Sombria). The keyboard text
# window must be wrapped on the first frame drawn once the game classes
# exist. Ruby 1.8-compatible: runs on every Ruby the engine ships.
TEXT_INPUT_POSTLOAD = File.expand_path(
  File.join(File.dirname(__FILE__), '..', 'scripts', 'postload', 'text_input_compat.rb')
)

$checks = 0
def check(condition, message)
  $checks += 1
  return if condition
  puts 'FAIL: ' + message
  exit(1)
end

module Input
  class << self
    attr_accessor :text_input, :pending_text, :triggered, :repeated
  end
  self.text_input = false
  self.pending_text = ''
  self.triggered = {}
  self.repeated = {}

  def self.gets
    value = pending_text
    self.pending_text = ''
    value
  end

  def self.triggerex?(code)
    triggered[code] ? true : false
  end

  def self.repeatex?(code)
    repeated[code] ? true : false
  end
end

module Graphics
  @frames = 0
  class << self
    attr_reader :frames
  end

  def self.update
    @frames += 1
    nil
  end
end

load TEXT_INPUT_POSTLOAD
check(Graphics.respond_to?(:runner_text_input_before_late_update),
      'the late install must wait for Graphics.update')

Graphics.update
check(Graphics.frames == 1, 'a frame before the game classes must still run')
check(!RunnerRuby18TextInputCompat.late_done?, 'nothing to install before the game loads')

# The game's scripts load: its classes and the legacy keyboard window.
class Game_Temp; end

Helper = Struct.new(:cursor)

class Window_TextEntry_Keyboard
  attr_accessor :active, :text
  attr_reader :inserted, :desktop_updates

  def initialize(text)
    @active = true
    @text = text.dup
    @helper = Helper.new(text.length)
    @inserted = []
    @desktop_updates = 0
  end

  def insert(character)
    @inserted << character
    @text << character
    @helper.cursor += 1
  end

  def delete
    @text = @text[0, @text.length - 1]
    @helper.cursor -= 1
  end

  def refresh; end

  # The desktop path: builds its Win32 handles, then polls virtual keys.
  def update
    @desktop_updates += 1
    @toUnicode ||= lambda { |*args| 0 }
    @getKeyboardState ||= lambda { |*args| 0 }
  end

  def dispose; end
end

check(!Window_TextEntry_Keyboard.method_defined?(:runner_ios_text_input_update),
      'the window is not wrapped before the first frame')
Graphics.update
check(Graphics.frames == 2, 'the frame that installs must run once')
check(Window_TextEntry_Keyboard.method_defined?(:runner_ios_text_input_update),
      'the first frame must wrap the late keyboard window')
check(RunnerRuby18TextInputCompat.late_done?, 'the late install must finish')

window = Window_TextEntry_Keyboard.new('Al')
window.update
check(window.desktop_updates == 1, 'the first update builds the desktop handles')
check(Input.text_input == true, 'a legacy window must open the native keyboard')

Input.pending_text = 'varo'
window.update
check(window.text == 'Alvaro', 'typed text must reach the window: ' + window.text.inspect)
check(window.desktop_updates == 1, 'the desktop key polling must not run again')

Input.triggered = { 0x08 => true }
window.update
check(window.text == 'Alvar', 'Backspace must erase one character')
Input.triggered = {}

window.dispose
check(Input.text_input == false, 'closing the window must close the keyboard')

10.times { Graphics.update }
check(Graphics.frames == 12, 'later frames must run once each')

# Evaluating the postload again changes nothing.
load TEXT_INPUT_POSTLOAD
again = Window_TextEntry_Keyboard.new('x')
again.update
Input.pending_text = 'y'
again.update
check(again.text == 'xy', 'a second evaluation must keep one wrapper')

puts 'PASS late text input patch (' + $checks.to_s + ' checks, Ruby ' + RUBY_VERSION + ')'
