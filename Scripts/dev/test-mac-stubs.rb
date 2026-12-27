#!/usr/bin/env ruby
# Behaviour tests for the six Ruby scripts that the Mac helper writes from
# Sources/RGSSRuntimeKit/RGSSRuntimeSession.swift: pokeinput.rb, pokefix.rb,
# disableautotiles.rb, inoritilemapfix.rb, inoritilemapfix_postload.rb and
# mapoptimizer.rb. Cases, named after their requirements:
#   TG1          "ruby -wc" prints exactly "Syntax OK" (only when
#                FGPLAY_TEST_RUBY names this same interpreter)
#   TG2 TG3 TG4  double load, odd interpreter states, ASCII / no backslash
#   TI1-TI12     pokeinput.rb                    (chapter I, section I.7)
#   TF1-TF5      pokefix.rb                      (chapter F, section F.3)
#   TD1-TD3      disableautotiles.rb             (chapter D, section D.3)
#   TT1-TT13     inoritilemapfix*.rb             (chapter T, section T.6)
#   TO1-TO3      mapoptimizer.rb                 (chapter O)
#   TG3A         the wrapper on Aventura Generica A's real CustomTilemap; only
#                when Zlib is already loaded (ruby -rzlib, or the packaged
#                1.8.7) and ~/FGplay-TestGames (or $FGPLAY_TESTGAMES) has it
# Running the file with Ruby 1.8.7, 1.9.3, 2.6 and 3.1 is TT14.
#
# By default the scripts are the Swift literals, extracted with Swift's
# closing-delimiter indentation rule. With --dir DIR (repeatable) a file of
# the same name in one of those folders is used instead, for instance the
# copies that prepareLaunch materializes; the six scripts under test must then
# come from a folder. win32_wrap.rb and mkxp_wrap.rb default to
# ThirdParty/mkxp-z/scripts/preload, essentials_legacy_input_postload.rb and
# ruby18textinputcompat_postload.rb to their Swift literals.
#
# Every case runs in a forked child of this interpreter, under small fakes of
# the engine (System, Graphics, Input, Win32API, Bitmap, Sprite, Rect, Table)
# and of the Essentials classes involved. Nothing is written to disk and
# nothing is required from the standard library.
#
# Run:  ruby Scripts/dev/test-mac-stubs.rb [--dir DIR]... [--only ID[,ID...]] [--list]
# Exit status: 0 when every check passes, 1 otherwise, 2 on a usage error.

REPO = File.expand_path('../..', File.dirname(__FILE__))
SWIFT_SOURCE = File.join(REPO, 'Sources', 'RGSSRuntimeKit', 'RGSSRuntimeSession.swift')
ENGINE_PRELOADS = File.join(REPO, 'ThirdParty', 'mkxp-z', 'scripts', 'preload')

STUB_SCRIPTS = [
  ['pokeinput.rb', 'pokeinput'],
  ['pokefix.rb', 'pokefix'],
  ['disableautotiles.rb', 'disableAutotiles'],
  ['inoritilemapfix.rb', 'inoriTilemapFix'],
  ['inoritilemapfix_postload.rb', 'inoriTilemapFixPostload'],
  ['mapoptimizer.rb', 'mapOptimizer']
]
NEIGHBOUR_SCRIPTS = [
  ['essentials_legacy_input_postload.rb', 'essentialsControlsPostload'],
  ['ruby18textinputcompat_postload.rb', 'ruby18TextInputCompatPostload']
]
ENGINE_SCRIPTS = ['win32_wrap.rb', 'mkxp_wrap.rb']

USAGE = 'usage: ruby Scripts/dev/test-mac-stubs.rb [--dir DIR]... [--only ID[,ID...]] [--list]'

$opt_dirs = []
$opt_only = nil
$opt_list = false
arguments = ARGV.dup
until arguments.empty?
  argument = arguments.shift
  case argument
  when '--dir'
    option_value = arguments.shift
    if option_value.nil?
      $stderr.puts USAGE
      exit 2
    end
    $opt_dirs << File.expand_path(option_value)
  when '--only'
    option_value = arguments.shift
    if option_value.nil?
      $stderr.puts USAGE
      exit 2
    end
    $opt_only = option_value.split(',').map { |id| id.strip.upcase }.reject { |id| id.empty? }
  when '--list'
    $opt_list = true
  when '-h', '--help'
    puts USAGE
    exit 0
  else
    $stderr.puts USAGE
    exit 2
  end
end

# ------------------------------------------------------------ sources
def read_bytes(path)
  File.open(path, 'rb') { |file| file.read }
end

def utf8(text)
  text.respond_to?(:force_encoding) ? text.dup.force_encoding('UTF-8') : text
end

def swift_text
  $swift_text ||= read_bytes(SWIFT_SOURCE)
end

# [text, raw lines] of `static let property = """ ... """`, after removing
# the closing delimiter's indentation from every line, as Swift does.
def swift_literal(property)
  lines = swift_text.split("\n", -1)
  opener = /\A\s*(?:private\s+)?static\s+let\s+#{property}\s*=\s*"""\s*\z/
  start = nil
  lines.each_with_index do |line, index|
    if line =~ opener
      start = index
      break
    end
  end
  raise "no Swift literal named #{property}" if start.nil?
  stop = start + 1
  stop += 1 while stop < lines.size && lines[stop] !~ /\A\s*"""\s*\z/
  raise "unterminated Swift literal #{property}" if stop >= lines.size
  indent = lines[stop][/\A\s*/]
  body = lines[(start + 1)...stop]
  text = body.map do |line|
    if line.index(indent) == 0
      line[indent.size..-1]
    elsif line.strip.empty?
      ''
    else
      raise "a line of #{property} is less indented than its closing delimiter: #{line.inspect}"
    end
  end.join("\n")
  [text, body]
end

SWIFT_ESCAPES = { '\\' => '\\', '"' => '"', "'" => "'", 'n' => "\n", 't' => "\t", 'r' => "\r", '0' => "\0" }

def swift_unescape(text, property)
  text.gsub(/\\(.)/m) do
    plain = SWIFT_ESCAPES[$1]
    raise "unsupported Swift escape in #{property}: #{$1.inspect}" if plain.nil?
    plain
  end
end

def find_in_dirs(name)
  $opt_dirs.each do |dir|
    path = File.join(dir, name)
    return path if File.file?(path)
  end
  nil
end

$sources = {}
$source_problems = []

def add_source(name, text, origin, raw_lines)
  $sources[name] = { 'text' => text, 'origin' => origin, 'raw' => raw_lines }
end

begin
  STUB_SCRIPTS.each do |name, property|
    path = find_in_dirs(name)
    if path
      text = read_bytes(path)
      add_source(name, text, path, text.split("\n", -1))
    elsif $opt_dirs.empty?
      text, body = swift_literal(property)
      add_source(name, text, 'RGSSRuntimeSession.swift:' + property, body)
    end
  end
  NEIGHBOUR_SCRIPTS.each do |name, property|
    path = find_in_dirs(name)
    if path
      add_source(name, read_bytes(path), path, nil)
    else
      text, _body = swift_literal(property)
      add_source(name, swift_unescape(text, property), 'RGSSRuntimeSession.swift:' + property, nil)
    end
  end
  ENGINE_SCRIPTS.each do |name|
    path = find_in_dirs(name) || File.join(ENGINE_PRELOADS, name)
    add_source(name, read_bytes(path), path, nil) if File.file?(path)
  end
rescue StandardError => error
  $source_problems << "#{error.class}: #{error.message}"
end

# ------------------------------------------------------------ case registry
$cases = []

# A case runs in a forked child unless `where` is 'parent'.
def test_case(id, needs, title, where = 'child', &body)
  $cases << { 'id' => id, 'needs' => needs, 'title' => title, 'where' => where, 'body' => body }
end

# ------------------------------------------------------------ checks (child)
def fx_report(kind, label, detail = nil)
  line = kind + "\t" + label.to_s.gsub(/\s+/, ' ')
  line << "\t" + detail.to_s.gsub(/\s+/, ' ') unless detail.nil?
  $fx_out.write(line + "\n")
  $fx_out.flush
end

def check(label, actual, expected)
  if actual == expected
    fx_report('ok', label)
    true
  else
    fx_report('FAIL', label, "got #{actual.inspect}, expected #{expected.inspect}")
    false
  end
end

def check_no_error(label)
  yield
  fx_report('ok', label)
  true
rescue Exception => error
  fx_report('FAIL', label, "raised #{error.class}: #{error.message}")
  false
end

def check_raises(label, kind)
  yield
  fx_report('FAIL', label, "nothing was raised, expected #{kind}")
  false
rescue kind
  fx_report('ok', label)
  true
end

def fx_note(text)
  fx_report('note', text)
end

def fx_load(name)
  source = $sources[name]
  raise "no source for #{name}" if source.nil?
  eval(utf8(source['text']), TOPLEVEL_BINDING, source['origin'])
end

# Collects what Ruby prints as warnings while the block runs with -w on.
class FxWarningSink
  attr_reader :text

  def initialize
    @text = ''
  end

  def write(*parts)
    parts.each { |part| @text << part.to_s }
    parts.join.size
  end

  def print(*parts)
    write(*parts)
    nil
  end

  def puts(*parts)
    parts.each { |part| write(part.to_s, "\n") }
    nil
  end

  def flush
    self
  end
end

def fx_warnings
  sink = FxWarningSink.new
  saved_stderr = $stderr
  saved_verbose = $VERBOSE
  $stderr = sink
  $VERBOSE = true
  begin
    yield
  ensure
    $stderr = saved_stderr
    $VERBOSE = saved_verbose
  end
  sink.text
end

def fx_constants
  Object.constants.map { |name| name.to_s }.sort
end

def fx_globals
  global_variables.map { |name| name.to_s }.sort
end

# ------------------------------------------------------------ engine fakes (I)
ENGINE_FAKES = <<-'RUBY'
$fx_log = []
$fx_states = Array.new(512, false)
$fx_frame = 1
$fx_updates = 0
$fx_raw_reads = 0
$fx_mouse_down = false
$fx_update_hook = nil

module System
  def self.is_windows?
    false
  end

  def self.telemetry(line)
    $fx_log << line.to_s
    nil
  end

  def self.puts(*args)
    args.each { |arg| $fx_log << arg.to_s }
    nil
  end
end

module Graphics
  def self.update
    nil
  end

  def self.frame_count
    $fx_frame
  end

  def self.width
    640
  end

  def self.height
    480
  end
end

module Input
  MOUSELEFT = 1001
  MOUSERIGHT = 1002
  MOUSEMIDDLE = 1003

  def self.update
    $fx_updates += 1
    $fx_update_hook.call if $fx_update_hook
    nil
  end

  def self.raw_key_states
    $fx_raw_reads += 1
    $fx_states
  end

  def self.press?(*_args)
    $fx_mouse_down
  end
end

# Stand-in for the engine's native Win32API, as in test-mac-win32-oem.rb.
class Win32API
  def initialize(*_args)
    raise 'no native Win32API in this test'
  end

  def call(*_args)
    raise 'no native Win32API in this test'
  end
end
RUBY

ESSENTIALS_INPUT_FAKES = <<-'RUBY'
class PokemonSystem
end

def _INTL(*args)
  args.first
end
RUBY

# Byte buffer for GetKeyboardState (1.8.7 strings have no setbyte).
class FxKeyBuffer
  def initialize
    @bytes = Array.new(256, 0)
  end

  def setbyte(index, value)
    @bytes[index] = value
  end

  def getbyte(index)
    @bytes[index]
  end
end

TWIN_KEYS = [
  [0x0D, [:RETURN, :RETURN2, :KP_ENTER]],
  [0x08, [:BACKSPACE, :DELETE]],
  [0x10, [:LSHIFT, :RSHIFT]],
  [0x11, [:LCTRL, :RCTRL]],
  [0x12, [:LALT, :RALT]]
]

OEM_KEYS = [
  [0xBA, :SEMICOLON], [0xBB, :EQUALS], [0xBC, :COMMA], [0xBD, :MINUS],
  [0xBE, :PERIOD], [0xBF, :SLASH], [0xC0, :GRAVE], [0xDB, :LEFTBRACKET],
  [0xDC, :BACKSLASH], [0xDD, :RIGHTBRACKET], [0xDE, :APOSTROPHE]
]

def fx_engine(options = {})
  eval(ENGINE_FAKES, TOPLEVEL_BINDING, 'engine-fakes.rb')
  (class << Graphics; self; end).send(:remove_method, :frame_count) if options['no_frame_count']
  (class << Input; self; end).send(:remove_method, :raw_key_states) if options['no_raw_key_states']
  ENV['LC_ALL'] = 'en_US.UTF-8'
  fx_load('win32_wrap.rb')
  fx_load('mkxp_wrap.rb') if options['mkxp_wrap']
end

# A fresh snapshot with only these SDL keys down, on a new frame.
def fx_press(*symbols)
  $fx_states = Array.new(512, false)
  symbols.each { |symbol| $fx_states[Scancodes::SDL[symbol]] = true }
  $fx_frame += 1
end

def fx_hex(vk)
  format('0x%02X', vk)
end

def fx_key_lines
  $fx_log.select { |line| line.index('customLegacyControls key=') }
end

def fx_key_line(vk, source)
  'RGSS Ruby telemetry: customLegacyControls key=0x' + vk.to_s(16) + ' source=' + source
end

def fx_input_surface
  surface = {}
  meta = class << Input; self; end
  (meta.public_instance_methods(false) + meta.protected_instance_methods(false) +
   meta.private_instance_methods(false)).each do |name|
    surface['Input.' + name.to_s] = Input.method(name)
  end
  (Object.public_instance_methods(false) + Object.protected_instance_methods(false) +
   Object.private_instance_methods(false)).each do |name|
    surface['Object#' + name.to_s] = Object.instance_method(name)
  end
  surface
end

def fx_scancode_tables
  [Scancodes.constants.map { |name| name.to_s }.sort,
   Scancodes::SDL.inspect, Scancodes::SDL.default,
   Scancodes::WIN32.inspect, Scancodes::WIN32INV.inspect,
   Scancodes::WIN2SDL.inspect, Scancodes::WIN2SDL.default]
end

# ------------------------------------------------------------ TI: pokeinput.rb
INPUT_NEEDS = ['pokeinput.rb', 'win32_wrap.rb']

test_case('TI1', INPUT_NEEDS, 'one native refresh per frame (RI1, RI2, RI17)') do
  fx_engine
  fx_load('pokeinput.rb')
  check('loading does not refresh', $fx_updates, 0)
  fx_press(:RETURN)
  results = []
  5.times { results << common_keystate(0x0D) }
  check('five queries in one frame read RETURN', results, [1, 1, 1, 1, 1])
  check('one native update for five queries', $fx_updates, 1)
  Input.codex_parity_raw_key_states
  Input.codex_parity_raw_key_pressed?(0x0D)
  Input.codex_parity_raw_key_pressed?(0x0D, nil)
  check('the other query paths reuse that frame', $fx_updates, 1)
  check('... and read the native snapshot once (I.9: reuse within the frame)', $fx_raw_reads, 1)
  fx_press(:KP_ENTER)
  check('next frame: KP_ENTER reads as 0x0D', common_keystate(0x0D), 1)
  check('second native update on the next frame', $fx_updates, 2)
  $fx_frame += 1
  check('a frame without queries does not refresh', $fx_updates, 2)
  check('states passed in are used as given', Input.codex_parity_raw_key_pressed?(0x0D, $fx_states), true)
  check('... without refreshing', $fx_updates, 2)
  snapshot = Input.codex_parity_raw_key_states
  check('codex_parity_raw_key_states refreshes and returns the native object',
        [snapshot.equal?($fx_states), $fx_updates], [true, 3])
  $fx_inner = nil
  $fx_update_hook = lambda { $fx_inner = common_keystate(0x0D) }
  fx_press(:RETURN)
  outer = common_keystate(0x0D)
  $fx_update_hook = nil
  check('an update that queries keys does not recurse', [outer, $fx_inner, $fx_updates], [1, 1, 4])
  $fx_update_hook = lambda { raise ArgumentError, 'native update failed' }
  fx_press(:RETURN)
  first = common_keystate(0x0D)
  $fx_update_hook = nil
  second = common_keystate(0x0D)
  check('a failing update is swallowed and retried in the same frame', [first, second, $fx_updates], [1, 1, 6])
  common_keystate(0x0D)
  check('... and noted once it succeeds', $fx_updates, 6)
end

test_case('TI1', INPUT_NEEDS, 'without Graphics.frame_count every query refreshes (RI2)') do
  fx_engine('no_frame_count' => true)
  fx_load('pokeinput.rb')
  fx_press(:A)
  results = []
  3.times { results << common_keystate(0x41) }
  check('three queries read A', results, [1, 1, 1])
  check('three queries, three native updates', $fx_updates, 3)
end

test_case('TI2', INPUT_NEEDS, 'the refresh uses the functions captured at load (RI1)') do
  fx_engine
  fx_load('pokeinput.rb')
  $fx_game_updates = 0
  eval(<<-'RUBY', TOPLEVEL_BINDING, 'game-input.rb')
    module Input
      class << self
        def update
          $fx_game_updates += 1
          nil
        end

        def raw_key_states
          Array.new(512, false)
        end
      end
    end
  RUBY
  fx_press(:A)
  check('A reads from the captured native snapshot', common_keystate(0x41), 1)
  check('the captured native update ran', $fx_updates, 1)
  check("the game's own update did not run", $fx_game_updates, 0)
  check('codex_parity_raw_key_states is the native snapshot', Input.codex_parity_raw_key_states.equal?($fx_states), true)
end

test_case('TI3', INPUT_NEEDS, 'physical equivalents of five virtual keys (RI8)') do
  fx_engine
  fx_load('pokeinput.rb')
  TWIN_KEYS.each do |vk, symbols|
    symbols.each do |symbol|
      fx_press(symbol)
      check("#{symbol} alone reads VK #{fx_hex(vk)}",
            [common_keystate(vk), Input.codex_parity_raw_key_pressed?(vk)], [1, true])
    end
  end
  fx_press(:DELETE)
  check('DELETE reads as 0x08 and 0x2E', [common_keystate(0x08), common_keystate(0x2E)], [1, 1])
  fx_press(:LSHIFT)
  check('LSHIFT reads as 0x10 and 0xA0', [common_keystate(0x10), common_keystate(0xA0)], [1, 1])
  fx_press(:RALT)
  check('RALT reads as 0x12 and 0xA5', [common_keystate(0x12), common_keystate(0xA5)], [1, 1])
  fx_press
  check('nothing down: the five read 0', TWIN_KEYS.map { |vk, _symbols| common_keystate(vk) }, [0, 0, 0, 0, 0])
end

test_case('TI4', INPUT_NEEDS, 'generic resolution through WIN32INV, SDL and WIN2SDL (RI9)') do
  fx_engine
  fx_load('pokeinput.rb')
  fx_press(:A, :LEFT, :KP_0, :F5, :ESCAPE, :SPACE)
  check('A LEFT NUMPAD0 F5 ESCAPE SPACE', [0x41, 0x25, 0x60, 0x74, 0x1B, 0x20].map { |vk| common_keystate(vk) },
        [1, 1, 1, 1, 1, 1])
  fx_press
  check('... and 0 when released', [0x41, 0x25, 0x60, 0x74, 0x1B, 0x20].map { |vk| common_keystate(vk) },
        [0, 0, 0, 0, 0, 0])
  OEM_KEYS.each do |vk, symbol|
    fx_press(symbol)
    check("#{fx_hex(vk)} reads #{symbol}", common_keystate(vk), 1)
  end
  # win32_wrap.rb has no such VK of its own, so add one to the tables.
  orphan = (0xE8..0xFE).find { |vk| Scancodes::WIN32INV[vk].nil? }
  check("#{fx_hex(orphan)} is free in WIN32INV", Scancodes::WIN32INV[orphan], nil)
  Scancodes::WIN32INV[orphan] = :FX_NOT_AN_SDL_KEY
  $fx_states = Array.new(512, true)
  $fx_frame += 1
  check("a Windows name that is neither an SDL symbol nor a WIN2SDL key reads 0 with every cell down, " \
        "although WIN2SDL defaults to :UNKNOWN", [Scancodes::WIN2SDL[:FX_NOT_AN_SDL_KEY], common_keystate(orphan)], [:UNKNOWN, 0])
  Scancodes::WIN2SDL[:FX_NOT_AN_SDL_KEY] = :B
  fx_press(:B)
  check("... and reads B once WIN2SDL has it as a key", common_keystate(orphan), 1)
  fx_press(:A)
  check("... and 0 while B is up", common_keystate(orphan), 0)
end

test_case('TI5', INPUT_NEEDS, 'no other equivalences, mouse buttons read up (RI11)') do
  fx_engine
  fx_load('pokeinput.rb')
  fx_press(:SPACE)
  check('SPACE down: 0x0D reads 0, 0x20 reads 1', [common_keystate(0x0D), common_keystate(0x20)], [0, 1])
  fx_press(:C)
  check('C down: 0x0D reads 0, 0x43 reads 1', [common_keystate(0x0D), common_keystate(0x43)], [0, 1])
  fx_press(:W)
  check('W down: 0x26 (UP) reads 0', common_keystate(0x26), 0)
  fx_press(:UP)
  check('UP down: 0x57 (W) reads 0', common_keystate(0x57), 0)
  fx_press(:A, :S, :D)
  check('A S D down: LEFT DOWN RIGHT read 0', [common_keystate(0x25), common_keystate(0x28), common_keystate(0x27)], [0, 0, 0])
  fx_press(:LEFT, :DOWN, :RIGHT)
  check('arrows down: A S D read 0', [common_keystate(0x41), common_keystate(0x53), common_keystate(0x44)], [0, 0, 0])
  fx_press
  $fx_mouse_down = true
  check('engine mouse down: 0x01 0x02 0x04 read 0', [common_keystate(0x01), common_keystate(0x02), common_keystate(0x04)], [0, 0, 0])
  check('... also through GetAsyncKeyState', Win32API.new('user32', 'GetAsyncKeyState', 'i', 'i').call(0x01), 0)
end

test_case('TI6', INPUT_NEEDS, 'cell values and key codes (RI5, RI7, RI10, RI17)') do
  fx_engine
  fx_load('pokeinput.rb')
  scan = Scancodes::SDL[:B]
  [[true, true], [false, false], [nil, false], [0, false], [1, true], [0x80, true]].each do |value, expected|
    states = Array.new(512, false)
    states[scan] = value
    check("cell #{value.inspect} in the given states", Input.codex_parity_raw_key_pressed?(0x42, states), expected)
    $fx_states = states
    $fx_frame += 1
    check("cell #{value.inspect} in the native snapshot", common_keystate(0x42), expected ? 1 : 0)
  end
  states = Array.new(512, false)
  states[scan] = Object.new
  check('a cell without to_i reads up', Input.codex_parity_raw_key_pressed?(0x42, states), false)
  check('nil states read up', Input.codex_parity_raw_key_pressed?(0x42, false), false)
  down = Array.new(512, true)
  check('the result is exactly true', Input.codex_parity_raw_key_pressed?(0x42, down).equal?(true), true)
  check('or exactly false', Input.codex_parity_raw_key_pressed?(0x42, Array.new(512, false)).equal?(false), true)
  $fx_states = down
  $fx_frame += 1
  codes = [0x01, 0, -5, 0xFF, nil, 'abc', Object.new]
  check('0x01 0 -5 0xFF nil "abc" and an object read 0', codes.map { |code| common_keystate(code) }, [0, 0, 0, 0, 0, 0, 0])
  check('... and false', codes.map { |code| Input.codex_parity_raw_key_pressed?(code) }, [false, false, false, false, false, false, false])
  check('codes are converted with to_i', [common_keystate('65'), common_keystate(65.7)], [1, 1])
  check('common_keystate returns Integer 1', common_keystate(0x41).equal?(1), true)
end

test_case('TI6', ['pokeinput.rb'], 'without Scancodes every key reads up (RI7)') do
  eval(ENGINE_FAKES, TOPLEVEL_BINDING, 'engine-fakes.rb')
  $fx_states = Array.new(512, true)
  fx_load('pokeinput.rb')
  check('common_keystate(0x41) is 0', common_keystate(0x41), 0)
  check('codex_parity_raw_key_pressed?(0x0D) is false', Input.codex_parity_raw_key_pressed?(0x0D), false)
end

test_case('TI7', INPUT_NEEDS + ['ruby18textinputcompat_postload.rb'],
          'RunnerRuby18TextInputCompat is asked on every query (RI6)') do
  fx_engine
  fx_load('pokeinput.rb')
  ENV['MKXPZ_RGSS_TELEMETRY'] = '1'
  ENV['MKXPZ_RGSS_VERBOSE_INPUT_TELEMETRY'] = '1'
  fx_press(:A, :RETURN)
  check('before the text helper exists A reads 1', common_keystate(0x41), 1)
  fx_load('ruby18textinputcompat_postload.rb')
  RunnerRuby18TextInputCompat.enable_text_input
  fx_press(:A, :RETURN)
  check('text entry on: A reads up', [common_keystate(0x41), Input.codex_parity_raw_key_pressed?(0x41)], [0, false])
  check('... also with the states given', Input.codex_parity_raw_key_pressed?(0x41, $fx_states), false)
  check('... and through GetAsyncKeyState', Win32API.new('user32', 'GetAsyncKeyState', 'i', 'i').call(0x41), 0)
  check('text entry on: RETURN (navigation) still reads 1', common_keystate(0x0D), 1)
  RunnerRuby18TextInputCompat.disable_text_input
  fx_press(:A)
  check('text entry off: A reads 1 again', common_keystate(0x41), 1)
  check('suppressed queries were not noted as releases',
        fx_key_lines.select { |line| line.index('key=0x41 ') }, [fx_key_line(0x41, 'A')])
end

test_case('TI8', INPUT_NEEDS, 'effect on the Win32API emulation (RI14)') do
  fx_engine
  fx_load('pokeinput.rb')
  async = Win32API.new('user32', 'GetAsyncKeyState', 'i', 'i')
  single = Win32API.new('user32', 'GetKeyState', 'i', 'i')
  board = Win32API.new('user32', 'GetKeyboardState', 'p', 'i')
  fx_press(:A, :KP_ENTER)
  check('GetAsyncKeyState: A down, B up', [async.call(0x41), async.call(0x42)], [0x8000, 0])
  check('GetAsyncKeyState: KP_ENTER is 0x0D', async.call(0x0D), 0x8000)
  check('GetKeyState: A down, B up', [single.call(0x41), single.call(0x42)], [1, 0])
  buffer = FxKeyBuffer.new
  check('GetKeyboardState returns 1', board.call(buffer), 1)
  # 0x80 while held; the low "toggled" bit flips on each press, as on Windows.
  check('GetKeyboardState: 0x81 for A and RETURN (first press), 0 for B',
        [buffer.getbyte(0x41), buffer.getbyte(0x0D), buffer.getbyte(0x42)], [0x81, 0x81, 0])
end

test_case('TI9', INPUT_NEEDS + ['essentials_legacy_input_postload.rb'],
          'no recursion with essentials_legacy_input_postload.rb (RI13, DM1)') do
  fx_engine
  fx_load('pokeinput.rb')
  eval(ESSENTIALS_INPUT_FAKES, TOPLEVEL_BINDING, 'essentials-fakes.rb')
  ours = Input.method(:codex_parity_raw_key_pressed?)
  check_no_error('the essentials postload loads after pokeinput') { fx_load('essentials_legacy_input_postload.rb') }
  check('the postload redefined Input.codex_parity_raw_key_pressed?', Input.method(:codex_parity_raw_key_pressed?) == ours, false)
  fx_press(:A)
  result = nil
  check_no_error('common_keystate(0x41) raises nothing') { result = common_keystate(0x41) }
  check('common_keystate(0x41) with A down', result, 1)
  pressed = nil
  check_no_error('Input.codex_parity_raw_key_pressed?(0x41) raises nothing') do
    pressed = Input.codex_parity_raw_key_pressed?(0x41)
  end
  check('Input.codex_parity_raw_key_pressed?(0x41) with A down', pressed, true)
  check('GetAsyncKeyState(0x41) with A down', Win32API.new('user32', 'GetAsyncKeyState', 'i', 'i').call(0x41), 0x8000)
  fx_press
  check('A up: 0 and false', [common_keystate(0x41), Input.codex_parity_raw_key_pressed?(0x41)], [0, false])
  fx_press(:RETURN)
  check('RETURN through the redefined method', Input.codex_parity_raw_key_pressed?(0x0D), true)
end

test_case('TI10', INPUT_NEEDS, 'key telemetry (RI15, RG7)') do
  fx_engine
  fx_load('pokeinput.rb')
  ENV['MKXPZ_RGSS_TELEMETRY'] = '1'
  ENV['MKXPZ_RGSS_VERBOSE_INPUT_TELEMETRY'] = '1'
  [[:RETURN], [:RETURN], [:Z], [], [:RETURN]].each do |keys|
    fx_press(*keys)
    common_keystate(0x0D)
    common_keystate(0x5A)
  end
  check('RETURN, RETURN, Z, none, RETURN: three lines', $fx_log,
        [fx_key_line(0x0D, 'RETURN'), fx_key_line(0x5A, 'Z'), fx_key_line(0x0D, 'RETURN')])
  $fx_log.clear
  fx_press
  common_keystate(0x0D)
  fx_press(:KP_ENTER)
  common_keystate(0x0D)
  check('KP_ENTER is named as the source', $fx_log, [fx_key_line(0x0D, 'KP_ENTER')])
  $fx_log.clear
  fx_press(:KP_0, :RALT)
  common_keystate(0x60)
  Input.codex_parity_raw_key_pressed?(0x12)
  check('generic and equivalent sources, through both entry points', $fx_log,
        [fx_key_line(0x60, 'KP_0'), fx_key_line(0x12, 'RALT')])
  $fx_log.clear
  ENV['MKXPZ_RGSS_VERBOSE_INPUT_TELEMETRY'] = '0'
  fx_press
  common_keystate(0x41)
  fx_press(:A)
  common_keystate(0x41)
  check('verbose input telemetry "0": no line', $fx_log, [])
  ENV['MKXPZ_RGSS_VERBOSE_INPUT_TELEMETRY'] = '1'
  ENV['MKXPZ_RGSS_TELEMETRY'] = '0'
  fx_press
  common_keystate(0x42)
  fx_press(:B)
  common_keystate(0x42)
  check('telemetry "0": no line', $fx_log, [])
  ENV['MKXPZ_RGSS_TELEMETRY'] = '1'
  common_keystate(0x42)
  check('nothing was noted while telemetry was off', $fx_log, [fx_key_line(0x42, 'B')])
  $fx_log.clear
  $fx_mkxp_log = []
  eval(<<-'RUBY', TOPLEVEL_BINDING, 'mkxp-telemetry.rb')
    module MKXP
      def self.telemetry(line)
        $fx_mkxp_log << line
        nil
      end
    end
  RUBY
  (class << System; self; end).send(:remove_method, :telemetry)
  fx_press(:C)
  common_keystate(0x43)
  check('without System.telemetry the line goes to MKXP.telemetry', [$fx_log, $fx_mkxp_log], [[], [fx_key_line(0x43, 'C')]])
  eval(<<-'RUBY', TOPLEVEL_BINDING, 'failing-telemetry.rb')
    module MKXP
      def self.telemetry(_line)
        raise IOError, 'telemetry pipe closed'
      end
    end
  RUBY
  fx_press
  common_keystate(0x44)
  fx_press(:D)
  check('a failing channel is ignored', common_keystate(0x44), 1)
end

test_case('TI11', INPUT_NEEDS + ['mkxp_wrap.rb'], 'Input.raw_key_states stays native (RI4)') do
  fx_engine('mkxp_wrap' => true)
  fx_load('pokeinput.rb')
  fx_press(:A)
  states = Input.raw_key_states
  check('Input.raw_key_states is the native object', states.equal?($fx_states), true)
  check('... and does not refresh', $fx_updates, 0)
  wrapped = nil
  check_no_error('MKXP.raw_key_states raises nothing') { wrapped = MKXP.raw_key_states }
  check('MKXP.raw_key_states gives the same snapshot', wrapped.equal?($fx_states), true)
  check('... still without refreshing', $fx_updates, 0)
  check('A still reads through common_keystate', common_keystate(0x41), 1)
end

test_case('TI11', INPUT_NEEDS, 'without Input.raw_key_states, MKXP.raw_key_states is read (RI3)') do
  fx_engine('no_raw_key_states' => true)
  $fx_mkxp_reads = 0
  eval(<<-'RUBY', TOPLEVEL_BINDING, 'mkxp-states.rb')
    module MKXP
      def self.raw_key_states
        $fx_mkxp_reads += 1
        $fx_states
      end
    end
  RUBY
  fx_load('pokeinput.rb')
  fx_press(:A)
  check('A reads 1 from MKXP.raw_key_states', common_keystate(0x41), 1)
  check('MKXP.raw_key_states was read', $fx_mkxp_reads > 0, true)
  check('codex_parity_raw_key_states returns that object', Input.codex_parity_raw_key_states.equal?($fx_states), true)
end

test_case('TI12', INPUT_NEEDS, 'only the interface appears or changes (RI16, RG8)') do
  fx_engine
  surface = fx_input_surface
  constants = fx_constants
  globals = fx_globals
  input_constants = Input.constants.map { |name| name.to_s }.sort
  tables = fx_scancode_tables
  fx_load('pokeinput.rb')
  after = fx_input_surface
  names = (surface.keys + after.keys).uniq.sort
  changed = names.select { |name| !surface.key?(name) || !after.key?(name) || !(surface[name] == after[name]) }
  allowed = ['Input.codex_parity_raw_key_states', 'Input.codex_parity_raw_key_pressed?',
             'Input.raw_key_states', 'Object#common_keystate']
  unexpected = changed.reject { |name| allowed.include?(name) || name.split(/[.#]/).last.index('fgplay_') == 0 }
  check('only interface or fgplay_ methods appear or change', unexpected, [])
  check('the two Input methods were added',
        ['Input.codex_parity_raw_key_states', 'Input.codex_parity_raw_key_pressed?'].map { |name| after.key?(name) }, [true, true])
  check('common_keystate was replaced and is private',
        [changed.include?('Object#common_keystate'), Object.private_method_defined?(:common_keystate)], [true, true])
  check('one new constant, FGplayRawKeyBridge', fx_constants - constants, ['FGplayRawKeyBridge'])
  check('no new global variables', fx_globals - globals, [])
  check('Input constants unchanged', Input.constants.map { |name| name.to_s }.sort, input_constants)
  check('Scancodes unchanged', fx_scancode_tables, tables)
  check('Input methods are public', [Input.respond_to?(:codex_parity_raw_key_states), Input.respond_to?(:codex_parity_raw_key_pressed?)], [true, true])
end

test_case('TG2', INPUT_NEEDS, 'pokeinput.rb loaded twice') do
  fx_engine
  warnings = fx_warnings do
    fx_load('pokeinput.rb')
    fx_load('pokeinput.rb')
  end
  check('no warnings with -w', warnings, '')
  fx_press(:A)
  results = []
  3.times { results << common_keystate(0x41) }
  check('same readings', results, [1, 1, 1])
  check('one native update per frame', $fx_updates, 1)
  fx_press(:RETURN2)
  check('equivalents still work', common_keystate(0x0D), 1)
end

test_case('TG3', ['pokeinput.rb'], 'pokeinput.rb in an empty interpreter') do
  check_no_error('loads without engine classes') { fx_load('pokeinput.rb') }
  check('common_keystate(0x41) is 0', common_keystate(0x41), 0)
  check('Input was not created', defined?(::Input).nil?, true)
end

test_case('TG3', ['pokeinput.rb'], 'pokeinput.rb with constants of other kinds') do
  eval("Input = 5\nScancodes = 'tables'\nGraphics = nil\nMKXP = 3\n", TOPLEVEL_BINDING, 'odd-constants.rb')
  check_no_error('loads') { fx_load('pokeinput.rb') }
  check('common_keystate(0x41) is 0', common_keystate(0x41), 0)
end

test_case('TG3', ['pokeinput.rb'], 'pokeinput.rb with an Input that has no native functions') do
  eval("module Input\nend\n", TOPLEVEL_BINDING, 'bare-input.rb')
  check_no_error('loads') { fx_load('pokeinput.rb') }
  check('common_keystate(0x41) is 0', common_keystate(0x41), 0)
  check('codex_parity_raw_key_states is nil', Input.codex_parity_raw_key_states, nil)
  check('codex_parity_raw_key_pressed?(0x41) is false', Input.codex_parity_raw_key_pressed?(0x41), false)
end

# ------------------------------------------------------------ TF: pokefix.rb
def fx_autosave_state
  [Object.private_method_defined?(:autosave), Object.public_method_defined?(:autosave)]
end

test_case('TF1', ['pokefix.rb'], 'closed gate: nothing is defined (RF1)') do
  constants = fx_constants
  fx_load('pokefix.rb')
  check('with $PokemonSystem never set', [defined?(DEFAULTSCREENZOOM), defined?(FontInstaller), defined?(GameJolt), fx_autosave_state],
        [nil, nil, nil, [false, false]])
  $PokemonSystem = nil
  fx_load('pokefix.rb')
  check('with $PokemonSystem = nil', [defined?(DEFAULTSCREENZOOM), defined?(FontInstaller), defined?(GameJolt), fx_autosave_state],
        [nil, nil, nil, [false, false]])
  check('no constants at all', fx_constants - constants, [])
end

test_case('TF2', ['pokefix.rb'], 'open gate: the four defaults (RF2-RF5, RF7)') do
  $PokemonSystem = Object.new
  printed = fx_warnings { fx_load('pokefix.rb') }
  check('DEFAULTSCREENZOOM is the Float 0.5', [DEFAULTSCREENZOOM, DEFAULTSCREENZOOM.class], [0.5, Float])
  check('FontInstaller is a module and install returns nil', [FontInstaller.class, FontInstaller.install], [Module, nil])
  check('GameJolt.login returns false', [GameJolt.class, GameJolt.login], [Module, false])
  check('autosave is a private method of Object', fx_autosave_state, [true, false])
  check('autosave returns nil, with or without arguments',
        [Object.new.instance_eval { autosave }, Object.new.send(:autosave, 1, 2)], [nil, nil])
  check('nothing printed', printed, '')
end

test_case('TF3', ['pokefix.rb'], 'existing zoom and FontInstaller are kept (RF2, RF3)') do
  eval("DEFAULTSCREENZOOM = 1.0\nmodule FontInstaller\n  def self.other\n    :kept\n  end\nend\n", TOPLEVEL_BINDING, 'game-settings.rb')
  $PokemonSystem = Object.new
  warnings = fx_warnings { fx_load('pokefix.rb') }
  check('zoom stays 1.0', DEFAULTSCREENZOOM, 1.0)
  check('FontInstaller keeps its other method', FontInstaller.other, :kept)
  check('install returns nil', FontInstaller.install, nil)
  check('no warnings', warnings, '')
end

test_case('TF4', ['pokefix.rb'], 'a GameJolt class does not stop the other parts (RF4, RF6, DM5)') do
  eval("class GameJolt\nend\nclass FontInstaller\nend\n", TOPLEVEL_BINDING, 'game-classes.rb')
  $PokemonSystem = Object.new
  check_no_error('loads') { fx_load('pokefix.rb') }
  check('GameJolt and FontInstaller classes are left alone',
        [GameJolt.class, GameJolt.respond_to?(:login), FontInstaller.class, FontInstaller.respond_to?(:install)],
        [Class, false, Class, false])
  check('zoom and autosave are installed', [DEFAULTSCREENZOOM, fx_autosave_state], [0.5, [true, false]])
end

test_case('TF5', ['pokefix.rb'], '$PokemonSystem = false opens the gate (RF1)') do
  $PokemonSystem = false
  fx_load('pokefix.rb')
  check('the four parts are defined', [DEFAULTSCREENZOOM, FontInstaller.install, GameJolt.login, fx_autosave_state],
        [0.5, nil, false, [true, false]])
end

test_case('TG2', ['pokefix.rb'], 'pokefix.rb loaded twice') do
  $PokemonSystem = Object.new
  warnings = fx_warnings do
    fx_load('pokefix.rb')
    fx_load('pokefix.rb')
  end
  check('no warnings with -w', warnings, '')
  check('same state', [DEFAULTSCREENZOOM, FontInstaller.install, GameJolt.login, fx_autosave_state],
        [0.5, nil, false, [true, false]])
end

test_case('TG3', ['pokefix.rb'], 'pokefix.rb with constants of other kinds') do
  eval("FontInstaller = 3\nGameJolt = 'x'\nDEFAULTSCREENZOOM = nil\n", TOPLEVEL_BINDING, 'odd-constants.rb')
  $PokemonSystem = Object.new
  check_no_error('loads') { fx_load('pokefix.rb') }
  check('the odd constants are left alone and autosave is installed',
        [FontInstaller, GameJolt, DEFAULTSCREENZOOM, fx_autosave_state], [3, 'x', nil, [true, false]])
end

# ------------------------------------------------------------ TD: disableautotiles.rb
test_case('TD1', ['disableautotiles.rb'], 'without Game_Map nothing is created (RD1, RD2, DM2)') do
  constants = fx_constants
  globals = fx_globals
  check_no_error('loads') { fx_load('disableautotiles.rb') }
  check('Game_Map is still undefined', defined?(Game_Map), nil)
  check('no constants and no globals', [fx_constants - constants, fx_globals - globals], [[], []])
end

test_case('TD2', ['disableautotiles.rb'], 'Game_Map#update keeps its behaviour (RD3, RD4, DM3)') do
  eval(<<-'RUBY', TOPLEVEL_BINDING, 'game-map.rb')
    class Game_Map
      def update(*args)
        $fx_map_calls << args
        yield(:block_seen) if block_given?
        :map_updated
      end
    end
  RUBY
  $fx_map_calls = []
  original = Game_Map.instance_method(:update)
  map = Game_Map.new
  seen = []
  check('before: update(1, 2) returns :map_updated', map.update(1, 2) { |value| seen << value }, :map_updated)
  warnings = fx_warnings { fx_load('disableautotiles.rb') }
  check('after one load: same result', map.update(1, 2) { |value| seen << value }, :map_updated)
  fx_load('disableautotiles.rb')
  check('after two loads: same result', map.update(1, 2) { |value| seen << value }, :map_updated)
  check('the arguments arrive unchanged', $fx_map_calls, [[1, 2], [1, 2], [1, 2]])
  check('the block arrives', seen, [:block_seen, :block_seen, :block_seen])
  check('the method itself is untouched', Game_Map.instance_method(:update) == original, true)
  check('no warnings', warnings, '')
end

test_case('TD3', ['disableautotiles.rb'], 'Game_Map as a module (RD1)') do
  eval("module Game_Map\nend\n", TOPLEVEL_BINDING, 'odd-game-map.rb')
  check_no_error('loads') { fx_load('disableautotiles.rb') }
  check('Game_Map is still that module', Game_Map.class, Module)
end

test_case('TG2', ['disableautotiles.rb'], 'disableautotiles.rb loaded twice') do
  warnings = fx_warnings do
    fx_load('disableautotiles.rb')
    fx_load('disableautotiles.rb')
  end
  check('no warnings with -w', warnings, '')
end

# ------------------------------------------------------------ TO: mapoptimizer.rb
def fx_public_singleton_methods(mod)
  mod.singleton_methods(false).map { |name| name.to_s }.sort
end

test_case('TO1', ['mapoptimizer.rb'], 'MapOptimizer.enabled? (RO1, RO2)') do
  constants = fx_constants
  fx_load('mapoptimizer.rb')
  check('MapOptimizer.enabled? is true', MapOptimizer.enabled?, true)
  check('MapOptimizer is a Module', MapOptimizer.class, Module)
  check('it defines nothing else', fx_public_singleton_methods(MapOptimizer), ['enabled?'])
  check('only MapOptimizer is new', fx_constants - constants, ['MapOptimizer'])
end

test_case('TO1', ['mapoptimizer.rb'], 'an existing MapOptimizer module keeps its methods (RO1)') do
  eval("module MapOptimizer\n  def self.other\n    :kept\n  end\nend\n", TOPLEVEL_BINDING, 'game-optimizer.rb')
  fx_load('mapoptimizer.rb')
  check('enabled? added, other kept', [MapOptimizer.enabled?, MapOptimizer.other], [true, :kept])
end

test_case('TO2', ['mapoptimizer.rb'], 'a MapOptimizer class (RO1)') do
  eval("class MapOptimizer\nend\n", TOPLEVEL_BINDING, 'game-optimizer.rb')
  check_no_error('loads') { fx_load('mapoptimizer.rb') }
  check('the class is left alone', [MapOptimizer.class, MapOptimizer.respond_to?(:enabled?)], [Class, false])
end

test_case('TO3', ['mapoptimizer.rb'], 'mapoptimizer.rb loaded twice (RG6)') do
  warnings = fx_warnings do
    fx_load('mapoptimizer.rb')
    fx_load('mapoptimizer.rb')
  end
  check('no warnings with -w', warnings, '')
  check('still true', MapOptimizer.enabled?, true)
end

test_case('TG3', ['mapoptimizer.rb'], 'mapoptimizer.rb with MapOptimizer = 7') do
  eval("MapOptimizer = 7\n", TOPLEVEL_BINDING, 'odd-optimizer.rb')
  check_no_error('loads') { fx_load('mapoptimizer.rb') }
  check('left alone', MapOptimizer, 7)
end

# ------------------------------------------------------------ TT: inoritilemapfix*.rb
TILE_FAKES = <<-'RUBY'
$fx_log = []
$fx_blits = []
$fx_bitmaps = []
$fx_new_failures = 0
$fx_blit_fails = false
$fx_stock_tiles = 0
$fx_stock_updates = 0
$fx_stock_update_args = nil
$fx_assignments = 0
$fx_clock = nil

module System
  def self.telemetry(line)
    $fx_log << line.to_s
    nil
  end
end

class Rect
  attr_reader :x, :y, :width, :height

  def initialize(x = 0, y = 0, width = 0, height = 0)
    set(x, y, width, height)
  end

  def set(x, y, width, height)
    @x = x
    @y = y
    @width = width
    @height = height
    self
  end

  def to_a
    [@x, @y, @width, @height]
  end
end

class Bitmap
  attr_reader :width, :height
  attr_writer :mega

  def initialize(width, height)
    if $fx_new_failures != 0
      $fx_new_failures -= 1 if $fx_new_failures > 0
      raise RuntimeError, 'fake Bitmap.new failure'
    end
    @width = width
    @height = height
    @mega = false
    @disposed = false
    $fx_bitmaps << self
  end

  def mega?
    @mega
  end

  def blt(x, y, source, rect, _opacity = 255)
    raise RuntimeError, 'fake blt failure' if $fx_blit_fails
    $fx_blits << ['blt', self, [x, y], source, rect.to_a]
  end

  def stretch_blt(dest, source, rect, _opacity = 255)
    raise RuntimeError, 'fake stretch_blt failure' if $fx_blit_fails
    $fx_blits << ['stretch_blt', self, dest.to_a, source, rect.to_a]
  end

  def draw_text(*_args)
    nil
  end

  def dispose
    @disposed = true
    nil
  end

  def disposed?
    @disposed
  end
end

class Sprite
  attr_reader :bitmap, :src_rect

  def initialize(_viewport = nil)
    @bitmap = nil
    @src_rect = Rect.new
  end

  def bitmap=(value)
    $fx_assignments += 1
    @bitmap = value
  end
end

class Table
  attr_reader :xsize, :ysize, :zsize

  def initialize(xsize, ysize = 1, zsize = 1)
    @xsize = xsize
    @ysize = ysize
    @zsize = zsize
    @cells = Array.new(xsize * ysize * zsize, 0)
  end

  def [](x, y = 0, z = 0)
    @cells[x + y * @xsize + z * @xsize * @ysize]
  end

  def []=(x, y, z, value)
    @cells[x + y * @xsize + z * @xsize * @ysize] = value
  end
end

class Game_Map
  attr_accessor :map_id, :data

  def initialize(map_id = 0, data = nil)
    @map_id = map_id
    @data = data
  end
end

class << Time
  alias_method :fx_real_now, :now

  def now
    $fx_clock.nil? ? fx_real_now : Time.at($fx_clock)
  end
end
RUBY

# The stock CustomTilemap, reduced to what the cache touches (Essentials
# v16-v17 "Tilemap_XP"): same instance variables and method signatures.
STOCK_TILEMAP = <<-'RUBY'
class CustomTilemap
  def initialize(tileset, tile_width = 32, tile_height = 32)
    @tileset = tileset
    @tileWidth = tile_width
    @tileHeight = tile_height
    @tileSrcWidth = 32
    @tileSrcHeight = 32
    @diffsizes = (tile_width != 32) || (tile_height != 32)
    @regularTileInfo = []
  end

  def getRegularTile(_sprite, _id)
    $fx_stock_tiles += 1
    :stock_tile
  end

  def update(*args)
    $fx_stock_updates += 1
    $fx_stock_update_args = args
    yield(:stock_block) if block_given?
    :stock_update
  end
end
RUBY

TILE_NEEDS = ['inoritilemapfix_postload.rb']
LOADED_LINE = 'RGSS Ruby telemetry: inori_tilemap_fix_loaded'
REFERENCE_IDS = [384, 385, 400, 1000, 1183, 2000, 3000]

def fx_tiles(options = {})
  eval(TILE_FAKES, TOPLEVEL_BINDING, 'tile-fakes.rb')
  eval(STOCK_TILEMAP, TOPLEVEL_BINDING, 'stock-tilemap.rb') unless options['no_tilemap']
  ENV['MKXPZ_RGSS_TELEMETRY'] = options['telemetry'] ? '1' : '0'
end

def fx_mega_tileset
  tileset = Bitmap.new(256, 25000)
  tileset.mega = true
  $fx_bitmaps.clear
  tileset
end

# 40x30x3 with the seven regular ids of section T.6 (some twice), an
# autotile (48) and empty cells.
def fx_reference_map(map_id)
  table = Table.new(40, 30, 3)
  table[3, 3, 0] = 48
  table[0, 0, 0] = 384
  table[5, 5, 0] = 385
  table[10, 10, 1] = 400
  table[11, 10, 1] = 400
  table[20, 15, 1] = 1000
  table[1, 1, 2] = 2000
  table[2, 2, 2] = 1183
  table[6, 6, 2] = 1183
  table[39, 29, 2] = 3000
  Game_Map.new(map_id, table)
end

def fx_tile_rect(id)
  [((id - 384) % 8) * 32, ((id - 384) / 8) * 32, 32, 32]
end

def fx_cached_ids(tilemap)
  cache = tilemap.instance_variable_get(:@regularTileInfo) || []
  ids = []
  cache.each_with_index { |bitmap, id| ids << id if bitmap }
  ids
end

def fx_blit_rows(tileset)
  $fx_blits.map { |kind, _target, where, source, rect| [kind, where, source.equal?(tileset), rect] }
end

def fx_lines_with(word)
  $fx_log.select { |line| line.index(word) }
end

def fx_ivars(object)
  object.instance_variables.map { |name| name.to_s }.sort
end

test_case('TT1', ['inoritilemapfix.rb'] + TILE_NEEDS, 'InoriTilemapFix.enabled? before and after the postload (RT1)') do
  constants = fx_constants
  fx_load('inoritilemapfix.rb')
  check('enabled? is true after the preload', InoriTilemapFix.enabled?, true)
  check('only enabled? is public on InoriTilemapFix', fx_public_singleton_methods(InoriTilemapFix), ['enabled?'])
  check('only InoriTilemapFix is new', fx_constants - constants, ['InoriTilemapFix'])
  fx_tiles
  fx_load('inoritilemapfix_postload.rb')
  check('still true after the postload', InoriTilemapFix.enabled?, true)
  check('the postload adds no public methods to InoriTilemapFix', fx_public_singleton_methods(InoriTilemapFix), ['enabled?'])
end

test_case('TT1', ['inoritilemapfix.rb'], 'an existing InoriTilemapFix module or class (RT1)') do
  eval("module InoriTilemapFix\n  def self.other\n    :kept\n  end\nend\n", TOPLEVEL_BINDING, 'old-marker.rb')
  fx_load('inoritilemapfix.rb')
  check('module: enabled? added, other kept', [InoriTilemapFix.enabled?, InoriTilemapFix.other], [true, :kept])
end

test_case('TG3', ['inoritilemapfix.rb'], 'inoritilemapfix.rb with an InoriTilemapFix class') do
  eval("class InoriTilemapFix\nend\n", TOPLEVEL_BINDING, 'old-marker.rb')
  check_no_error('loads') { fx_load('inoritilemapfix.rb') }
  check('the class is left alone', [InoriTilemapFix.class, InoriTilemapFix.respond_to?(:enabled?)], [Class, false])
end

test_case('TG2', ['inoritilemapfix.rb'], 'inoritilemapfix.rb loaded twice') do
  warnings = fx_warnings do
    fx_load('inoritilemapfix.rb')
    fx_load('inoritilemapfix.rb')
  end
  check('no warnings with -w', warnings, '')
  check('still true', InoriTilemapFix.enabled?, true)
end

test_case('TT2', TILE_NEEDS, 'tilesets that are not mega go to the stock method (RT4, RT5, RT8)') do
  fx_tiles('telemetry' => true)
  fx_load('inoritilemapfix_postload.rb')
  tileset = Bitmap.new(256, 16064)
  $fx_bitmaps.clear
  tilemap = CustomTilemap.new(tileset)
  ivars = fx_ivars(tilemap)
  sprite = Sprite.new
  $game_map = fx_reference_map(7)
  check('getRegularTile returns the stock result', tilemap.getRegularTile(sprite, 400), :stock_tile)
  check('the stock getRegularTile ran once', $fx_stock_tiles, 1)
  seen = []
  check('update returns the stock result', tilemap.update(:a, :b) { |value| seen << value }, :stock_update)
  check('... with the same arguments and block', [$fx_stock_update_args, seen], [[:a, :b], [:stock_block]])
  10.times { tilemap.update }
  check('no bitmaps are made', $fx_bitmaps.size, 0)
  check('no state is stored on the tilemap', fx_ivars(tilemap), ivars)
  check('@regularTileInfo is untouched', fx_cached_ids(tilemap), [])
  [nil, Object.new].each do |odd|
    tilemap.instance_variable_set(:@tileset, odd)
    check("tileset #{odd.inspect.split(':').first}: stock method", tilemap.getRegularTile(sprite, 400), :stock_tile)
  end
  failing = Bitmap.new(1, 1)
  def failing.mega?
    raise ArgumentError, 'disposed bitmap'
  end
  tilemap.instance_variable_set(:@tileset, failing)
  check('mega? raising counts as not mega', tilemap.getRegularTile(sprite, 400), :stock_tile)
  check('only the load line was emitted', $fx_log, [LOADED_LINE])
end

test_case('TT3', TILE_NEEDS, 'a mega tileset gets one-tile bitmaps (RT6, RT10, RT11)') do
  fx_tiles
  fx_load('inoritilemapfix_postload.rb')
  tileset = fx_mega_tileset
  tilemap = CustomTilemap.new(tileset)
  $game_map = fx_reference_map(7)
  sprite = Sprite.new
  result = tilemap.getRegularTile(sprite, 400)
  bitmap = sprite.bitmap
  check('getRegularTile returns nil', result, nil)
  check('the stock method is not called', $fx_stock_tiles, 0)
  check('one 32x32 bitmap', [$fx_bitmaps.size, bitmap.width, bitmap.height], [1, 32, 32])
  check('the sprite shows that bitmap', bitmap.equal?($fx_bitmaps[0]), true)
  check('one blt at (0, 0) from (0, 64, 32, 32) of the tileset', fx_blit_rows(tileset), [['blt', [0, 0], true, [0, 64, 32, 32]]])
  check('src_rect is (0, 0, 32, 32)', sprite.src_rect.to_a, [0, 0, 32, 32])
  check('kept in @regularTileInfo[400]', tilemap.instance_variable_get(:@regularTileInfo)[400].equal?(bitmap), true)
  assignments = $fx_assignments
  sprite.src_rect.set(9, 9, 9, 9)
  tilemap.getRegularTile(sprite, 400)
  check('the second request reuses it without copying', [$fx_bitmaps.size, $fx_blits.size], [1, 1])
  check('... does not reassign the same bitmap', $fx_assignments, assignments)
  check('... and resets src_rect', sprite.src_rect.to_a, [0, 0, 32, 32])
  other = Sprite.new
  tilemap.getRegularTile(other, 400)
  check('another sprite gets the same bitmap', other.bitmap.equal?(bitmap), true)
  bitmap.dispose
  tilemap.getRegularTile(sprite, 400)
  check('after dispose a new bitmap is made', [$fx_bitmaps.size, sprite.bitmap.equal?(bitmap), $fx_blits.size], [2, false, 2])
  tilemap.instance_variable_set(:@regularTileInfo, nil)
  tilemap.getRegularTile(sprite, 409)
  check('a nil @regularTileInfo becomes an array holding the tile',
        [tilemap.instance_variable_get(:@regularTileInfo).class, fx_cached_ids(tilemap)], [Array, [409]])
  check('tile 409 comes from (32, 96)', $fx_blits.last[4], [32, 96, 32, 32])
end

test_case('TT4', TILE_NEEDS, 'other tile sizes are stretched; @diffsizes is ignored (RT11)') do
  fx_tiles
  fx_load('inoritilemapfix_postload.rb')
  tileset = fx_mega_tileset
  tilemap = CustomTilemap.new(tileset, 48, 48)
  sprite = Sprite.new
  tilemap.getRegularTile(sprite, 400)
  check('a 48x48 bitmap', [sprite.bitmap.width, sprite.bitmap.height], [48, 48])
  check('stretch_blt to (0, 0, 48, 48) from (0, 64, 32, 32)', fx_blit_rows(tileset), [['stretch_blt', [0, 0, 48, 48], true, [0, 64, 32, 32]]])
  check('src_rect is (0, 0, 48, 48)', sprite.src_rect.to_a, [0, 0, 48, 48])
  $fx_blits.clear
  same = CustomTilemap.new(tileset)
  same.instance_variable_set(:@diffsizes, true)
  same.getRegularTile(Sprite.new, 385)
  check('equal sizes use blt even with @diffsizes', fx_blit_rows(tileset), [['blt', [0, 0], true, [32, 0, 32, 32]]])
  $fx_blits.clear
  wide = CustomTilemap.new(tileset, 64, 32)
  wide.instance_variable_set(:@diffsizes, false)
  wide.getRegularTile(Sprite.new, 392)
  check('different sizes stretch even without @diffsizes', fx_blit_rows(tileset), [['stretch_blt', [0, 0, 64, 32], true, [0, 32, 32, 32]]])
end

test_case('TT5', TILE_NEEDS, 'incremental prewarm over the 40x30x3 reference map (RT13-RT15)') do
  fx_tiles('telemetry' => true)
  fx_load('inoritilemapfix_postload.rb')
  tileset = fx_mega_tileset
  tilemap = CustomTilemap.new(tileset)
  $game_map = fx_reference_map(7)
  tilemap.getRegularTile(Sprite.new, 400)
  $fx_blits.clear
  made = []
  done_at = nil
  20.times do |round|
    tilemap.update
    made << $fx_bitmaps.size - 1
    done_at = round + 1 if done_at.nil? && !fx_lines_with('mega_tileset_prewarmed').empty?
  end
  check('new bitmaps after each update', made[0, 10], [0, 0, 0, 0, 0, 0, 0, 6, 6, 6])
  check('nothing more later', made.last, 6)
  check('the prewarm ends on update 9', done_at, 9)
  check('seven tiles cached', fx_cached_ids(tilemap), REFERENCE_IDS)
  check('the stock update ran every time', $fx_stock_updates, 20)
  check('tiles made lowest id first, 400 skipped', $fx_blits.map { |row| row[4] },
        [384, 385, 1000, 1183, 2000, 3000].map { |id| fx_tile_rect(id) })
  check('end line', fx_lines_with('mega_tileset_prewarmed'), ['RGSS Ruby telemetry: mega_tileset_prewarmed map_id=7 tile_count=6'])
end

test_case('TT6', TILE_NEEDS, 'only ids from 384 up, ascending, eight per update (RT13-RT15)') do
  fx_tiles('telemetry' => true)
  fx_load('inoritilemapfix_postload.rb')
  tileset = fx_mega_tileset
  tilemap = CustomTilemap.new(tileset)
  table = Table.new(4, 4, 1)
  table[0, 0, 0] = 383
  table[1, 0, 0] = -1
  ids = []
  (2...16).each do |cell|
    id = 900 - 25 * (cell - 2)
    ids << id
    table[cell % 4, cell / 4, 0] = id
  end
  $game_map = Game_Map.new(3, table)
  made = []
  4.times do
    tilemap.update
    made << $fx_bitmaps.size
  end
  check('8, then 14, then nothing more', made, [8, 14, 14, 14])
  check('in ascending id order', $fx_blits.map { |row| row[4] }, ids.sort.map { |id| fx_tile_rect(id) })
  check('383 and -1 are not made', fx_cached_ids(tilemap), ids.sort)
  check('end line after the third update', fx_lines_with('mega_tileset_prewarmed'),
        ['RGSS Ruby telemetry: mega_tileset_prewarmed map_id=3 tile_count=14'])
end

test_case('TT7', TILE_NEEDS, 'tile failures during the prewarm are swallowed (RT14)') do
  fx_tiles('telemetry' => true)
  fx_load('inoritilemapfix_postload.rb')
  tileset = fx_mega_tileset
  tilemap = CustomTilemap.new(tileset)
  table = Table.new(4, 4, 1)
  table[0, 0, 0] = 500
  table[1, 0, 0] = 501
  $game_map = Game_Map.new(4, table)
  $fx_new_failures = -1
  results = []
  3.times { results << tilemap.update }
  check('update keeps returning the stock result', results, [:stock_update, :stock_update, :stock_update])
  check('the stock update ran every time', $fx_stock_updates, 3)
  check('no bitmaps', $fx_bitmaps.size, 0)
  check('the prewarm ends with tile_count=0', fx_lines_with('mega_tileset_prewarmed'),
        ['RGSS Ruby telemetry: mega_tileset_prewarmed map_id=4 tile_count=0'])
  check('no mega_tileset_prewarm_failed', fx_lines_with('mega_tileset_prewarm_failed'), [])
end

test_case('TT7', TILE_NEEDS, 'a tile that fails once is retried on the next update (RT14)') do
  fx_tiles('telemetry' => true)
  fx_load('inoritilemapfix_postload.rb')
  tileset = fx_mega_tileset
  tilemap = CustomTilemap.new(tileset)
  table = Table.new(4, 4, 1)
  table[0, 0, 0] = 500
  table[1, 0, 0] = 501
  $game_map = Game_Map.new(4, table)
  $fx_new_failures = 1
  made = []
  4.times do
    tilemap.update
    made << fx_cached_ids(tilemap)
  end
  check('501 first, then the retried 500', made, [[501], [500, 501], [500, 501], [500, 501]])
  check('tile_count counts both', fx_lines_with('mega_tileset_prewarmed'),
        ['RGSS Ruby telemetry: mega_tileset_prewarmed map_id=4 tile_count=2'])
end

test_case('TT8', TILE_NEEDS, 'failures in getRegularTile reach the game (RT6)') do
  fx_tiles
  fx_load('inoritilemapfix_postload.rb')
  tileset = fx_mega_tileset
  tilemap = CustomTilemap.new(tileset)
  sprite = Sprite.new
  $fx_new_failures = 1
  check_raises('a Bitmap.new error reaches the caller', RuntimeError) { tilemap.getRegularTile(sprite, 400) }
  $fx_blit_fails = true
  check_raises('a blt error reaches the caller', RuntimeError) { tilemap.getRegularTile(sprite, 400) }
  check('the half-made bitmap was disposed', [$fx_bitmaps.size, $fx_bitmaps.last.disposed?], [1, true])
  check('nothing was cached', fx_cached_ids(tilemap), [])
  $fx_blit_fails = false
  tilemap.getRegularTile(sprite, 400)
  check('the next request works', [fx_cached_ids(tilemap), sprite.bitmap.disposed?], [[400], false])
end

class FxBrokenTable
  def initialize(kind)
    @kind = kind
  end

  def xsize
    raise @kind, 'broken map data'
  end

  def ysize
    1
  end

  def zsize
    1
  end
end

test_case('TT9', TILE_NEEDS, 'no current map: update only calls the stock method (RT8, RT16)') do
  fx_tiles('telemetry' => true)
  fx_load('inoritilemapfix_postload.rb')
  tileset = fx_mega_tileset
  tilemap = CustomTilemap.new(tileset)
  $game_map = nil
  check('update returns the stock result', tilemap.update, :stock_update)
  $game_map = Object.new
  tilemap.update
  $game_map = Game_Map.new(5, nil)
  tilemap.update
  $game_map = Game_Map.new(5, Object.new)
  tilemap.update
  check('the stock update ran four times', $fx_stock_updates, 4)
  check('no bitmaps and no state', [$fx_bitmaps.size, fx_cached_ids(tilemap)], [0, []])
  check('no telemetry but the load line', $fx_log, [LOADED_LINE])
  $game_map = Game_Map.new(6, FxBrokenTable.new(RuntimeError))
  3.times { tilemap.update }
  $game_map = Game_Map.new(6, FxBrokenTable.new(ArgumentError))
  2.times { tilemap.update }
  check('errors in the step: one line per exception class', fx_lines_with('mega_tileset_prewarm_failed'),
        ['RGSS Ruby telemetry: mega_tileset_prewarm_failed error=RuntimeError',
         'RGSS Ruby telemetry: mega_tileset_prewarm_failed error=ArgumentError'])
  check('... and the stock update still ran', $fx_stock_updates, 9)
end

test_case('TT10', TILE_NEEDS, 'a CustomTilemap without update (RT3)') do
  fx_tiles
  eval("class CustomTilemap\n  remove_method :update\nend\n", TOPLEVEL_BINDING, 'no-update.rb')
  check_no_error('loads') { fx_load('inoritilemapfix_postload.rb') }
  check('update is still absent', CustomTilemap.method_defined?(:update), false)
  tilemap = CustomTilemap.new(fx_mega_tileset)
  sprite = Sprite.new
  tilemap.getRegularTile(sprite, 400)
  check('getRegularTile is wrapped', [$fx_stock_tiles, sprite.bitmap.width], [0, 32])
end

test_case('TT10', TILE_NEEDS, 'a CustomTilemap without getRegularTile (RT3, DM4)') do
  fx_tiles
  eval("class CustomTilemap\n  remove_method :getRegularTile\nend\n", TOPLEVEL_BINDING, 'no-tile.rb')
  check_no_error('loads') { fx_load('inoritilemapfix_postload.rb') }
  check('getRegularTile is still absent', CustomTilemap.method_defined?(:getRegularTile), false)
  tilemap = CustomTilemap.new(fx_mega_tileset)
  $game_map = fx_reference_map(2)
  9.times { tilemap.update }
  check('update is wrapped and prewarms', [$fx_stock_updates, fx_cached_ids(tilemap)], [9, REFERENCE_IDS])
end

test_case('TT10', TILE_NEEDS, 'wrapped methods keep their visibility') do
  fx_tiles
  eval("class CustomTilemap\n  private :getRegularTile\nend\n", TOPLEVEL_BINDING, 'private-tile.rb')
  fx_load('inoritilemapfix_postload.rb')
  check('getRegularTile stays private, update public',
        [CustomTilemap.private_method_defined?(:getRegularTile), CustomTilemap.public_method_defined?(:update)], [true, true])
  tilemap = CustomTilemap.new(fx_mega_tileset)
  sprite = Sprite.new
  tilemap.send(:getRegularTile, sprite, 400)
  check('and still works', sprite.bitmap.width, 32)
end

test_case('TT11', TILE_NEEDS, 'without CustomTilemap only the load line (RT2)') do
  fx_tiles('telemetry' => true, 'no_tilemap' => true)
  check_no_error('loads') { fx_load('inoritilemapfix_postload.rb') }
  check('only inori_tilemap_fix_loaded', $fx_log, [LOADED_LINE])
  check('CustomTilemap is not created', defined?(CustomTilemap), nil)
end

test_case('TT11', TILE_NEEDS, 'telemetry off: no load line') do
  fx_tiles('no_tilemap' => true)
  fx_load('inoritilemapfix_postload.rb')
  check('no lines', $fx_log, [])
end

test_case('TT12', TILE_NEEDS, 'the postload evaluated twice (RG6)') do
  fx_tiles('telemetry' => true)
  warnings = fx_warnings do
    fx_load('inoritilemapfix_postload.rb')
    fx_load('inoritilemapfix_postload.rb')
  end
  check('no warnings with -w', warnings, '')
  check('one load line', fx_lines_with('inori_tilemap_fix_loaded'), [LOADED_LINE])
  tileset = fx_mega_tileset
  tilemap = CustomTilemap.new(tileset)
  $game_map = fx_reference_map(7)
  tilemap.getRegularTile(Sprite.new, 400)
  made = []
  10.times do
    tilemap.update
    made << $fx_bitmaps.size - 1
  end
  check('same prewarm as TT5', made, [0, 0, 0, 0, 0, 0, 0, 6, 6, 6])
  check('the stock methods run once per call', [$fx_stock_updates, $fx_stock_tiles], [10, 0])
  check('seven tiles cached', fx_cached_ids(tilemap), REFERENCE_IDS)
end

# Section T.5's measured sequence. Returns [lines, bitmaps made on demand,
# bitmaps made by the prewarm, cached ids].
def fx_reference_sequence(tileset)
  tilemap = CustomTilemap.new(tileset)
  map7 = fx_reference_map(7)
  $fx_clock = 1000.0
  $game_map = map7
  sprite = Sprite.new
  tilemap.getRegularTile(sprite, 400)
  tilemap.getRegularTile(sprite, 400)
  sprite.bitmap.dispose
  tilemap.getRegularTile(sprite, 400)
  on_demand = $fx_bitmaps.size
  9.times { tilemap.update }
  prewarmed = $fx_bitmaps.size - on_demand
  $game_map = Game_Map.new(8, map7.data)
  tilemap.update
  $game_map = map7
  12.times { tilemap.update }
  [$fx_log.dup, on_demand, prewarmed, fx_cached_ids(tilemap), tilemap]
end

test_case('TT13', TILE_NEEDS, 'the telemetry sequence of section T.5 (RT2, RT9, RT14, T.5)') do
  fx_tiles('telemetry' => true)
  fx_load('inoritilemapfix_postload.rb')
  tileset = fx_mega_tileset
  lines, on_demand, prewarmed, cached, tilemap = fx_reference_sequence(tileset)
  id = tileset.object_id.to_s
  check('the measured lines, in order', lines, [
    LOADED_LINE,
    'RGSS Ruby telemetry: mega_tileset_patch_applied map_id=7 tileset_id=' + id,
    'RGSS Ruby telemetry: compat_tileset_cache_probe map_id=7 tileset_id=' + id + ' prewarmed=0 cache_hits=1 cache_misses=2',
    'RGSS Ruby telemetry: mega_tileset_prewarmed map_id=7 tile_count=6',
    'RGSS Ruby telemetry: mega_tileset_patch_applied map_id=8 tileset_id=' + id,
    'RGSS Ruby telemetry: compat_tileset_cache_probe map_id=8 tileset_id=' + id + ' prewarmed=0 cache_hits=0 cache_misses=0'
  ])
  check('two bitmaps on demand, six prewarmed, seven cached', [on_demand, prewarmed, cached], [2, 6, REFERENCE_IDS])
  $fx_log.clear
  $fx_clock = 1004.9
  tilemap.update
  check('no probe before 5 s', $fx_log, [])
  $fx_clock = 1005.0
  tilemap.update
  tilemap.update
  check('one probe at 5 s with the totals of map 7', $fx_log,
        ['RGSS Ruby telemetry: compat_tileset_cache_probe map_id=7 tileset_id=' + id + ' prewarmed=6 cache_hits=1 cache_misses=8'])
end

test_case('TT13', TILE_NEEDS, 'telemetry off: no lines, same cache behaviour') do
  fx_tiles
  fx_load('inoritilemapfix_postload.rb')
  lines, on_demand, prewarmed, cached, _tilemap = fx_reference_sequence(fx_mega_tileset)
  check('no lines', lines, [])
  check('two bitmaps on demand, six prewarmed, seven cached', [on_demand, prewarmed, cached], [2, 6, REFERENCE_IDS])
end

test_case('TG3', TILE_NEEDS, 'the postload in an empty interpreter') do
  check_no_error('loads without engine or game classes') { fx_load('inoritilemapfix_postload.rb') }
end

test_case('TG3', TILE_NEEDS, 'the postload with CustomTilemap as a module') do
  eval("module CustomTilemap\n  def update\n    :module_update\n  end\nend\n", TOPLEVEL_BINDING, 'odd-tilemap.rb')
  check_no_error('loads') { fx_load('inoritilemapfix_postload.rb') }
  check('the module is left alone', CustomTilemap.instance_method(:update).arity, 0)
end

# Aventura Generica A's own CustomTilemap (sections "Tilemap_XP" and
# "MKXP_Compatibility"), read from the game when it is on this Mac.
def fx_aventura_sections
  root = ENV['FGPLAY_TESTGAMES'].to_s
  root = File.join(ENV['HOME'].to_s, 'FGplay-TestGames') if root.empty?
  path = File.join(root, 'Aventura Generica A', 'Data', 'Scripts.rxdata')
  return nil unless defined?(::Zlib) && File.file?(path)
  wanted = ['Tilemap_XP', 'MKXP_Compatibility']
  found = {}
  Marshal.load(read_bytes(path)).each do |entry|
    name = entry[1].to_s
    found[name] = Zlib::Inflate.inflate(entry[2]) if wanted.include?(name)
  end
  wanted.all? { |name| found.key?(name) } ? wanted.map { |name| [name, found[name]] } : nil
end

test_case('TG3A', TILE_NEEDS, "the wrapper on Aventura Generica A's CustomTilemap") do
  sections = fx_aventura_sections
  if sections.nil?
    fx_note('skipped: needs Zlib loaded and Aventura Generica A in FGplay-TestGames')
  else
    fx_tiles('no_tilemap' => true)
    $MKXP = true
    eval("class Tilemap\nend\n", TOPLEVEL_BINDING, 'rgss-tilemap.rb')
    sections.each do |name, code|
      check_no_error("the game's #{name} loads") { eval(code, TOPLEVEL_BINDING, name) }
    end
    check_no_error('the postload loads') { fx_load('inoritilemapfix_postload.rb') }
    tilemap = CustomTilemap.allocate
    tileset = Bitmap.new(256, 16064)
    {
      :@tileset => tileset, :@tileWidth => 32, :@tileHeight => 32, :@tileSrcWidth => 32,
      :@tileSrcHeight => 32, :@diffsizes => false, :@regularTileInfo => [], :@divided => false, :@tilesets => []
    }.each { |name, value| tilemap.instance_variable_set(name, value) }
    sprite = Sprite.new
    tilemap.getRegularTile(sprite, 400)
    check("not mega: the game's getRegularTile shows the tileset", [sprite.bitmap.equal?(tileset), sprite.src_rect.to_a],
          [true, [0, 64, 32, 32]])
    tileset.mega = true
    tilemap.getRegularTile(sprite, 400)
    check('mega: a 32x32 tile bitmap with a full src_rect', [sprite.bitmap.equal?(tileset), sprite.bitmap.width, sprite.src_rect.to_a],
          [false, 32, [0, 0, 32, 32]])
  end
end

# ------------------------------------------------------------ TG1, TG4 (parent)
def shell_quote(text)
  "'" + text.gsub("'", "'\\\\''") + "'"
end

def bytes_ascii?(text)
  text.unpack('C*').all? { |byte| byte < 0x80 }
end

test_case('TG4', [], 'the six scripts are ASCII without backslashes (RG3)', 'parent') do
  STUB_SCRIPTS.each do |name, _property|
    source = $sources[name]
    next if source.nil?
    raw = source['raw'].join("\n")
    check("#{name}: ASCII only", bytes_ascii?(raw), true)
    check("#{name}: no backslash", raw.index('\\').nil?, true)
  end
end

test_case('TG1', [], '"ruby -wc" prints exactly "Syntax OK" (RG2)', 'parent') do
  ruby = ENV['FGPLAY_TEST_RUBY'].to_s
  if ruby.empty?
    fx_note('skipped: set FGPLAY_TEST_RUBY to the path of this interpreter')
  else
    STUB_SCRIPTS.each do |name, _property|
      source = $sources[name]
      next if source.nil?
      output = IO.popen(shell_quote(ruby) + ' -wc - 2>&1', 'r+') do |pipe|
        pipe.write(source['text'])
        pipe.close_write
        pipe.read
      end
      check("#{name}: #{File.basename(ruby)} -wc", output.strip, 'Syntax OK')
    end
  end
end

# ------------------------------------------------------------ runner
if $opt_list
  $cases.each { |test| puts format('%-5s %s', test['id'], test['title']) }
  exit 0
end

unless $opt_only.nil?
  known = $cases.map { |test| test['id'] }
  unknown = $opt_only.reject { |id| known.include?(id) }
  unless unknown.empty?
    $stderr.puts "unknown case ids: #{unknown.join(', ')}"
    exit 2
  end
end

$results = []

def record(id, kind, label, detail)
  $results << [id, kind]
  return if kind == 'note' && label.nil?
  case kind
  when 'ok' then puts "ok   [#{id}] #{label}"
  when 'note' then puts "note [#{id}] #{label}"
  else puts "FAIL [#{id}] #{label}" + (detail.nil? ? '' : " -> #{detail}")
  end
end

def collect(id, output)
  count = 0
  output.split("\n").each do |line|
    kind, label, detail = line.split("\t", 3)
    next if kind.nil?
    record(id, kind, label, detail)
    count += 1 unless kind == 'note'
  end
  count
end

def run_in_child(test)
  $stdout.flush
  reader, writer = IO.pipe
  pid = fork do
    reader.close
    $fx_out = writer
    ENV['MKXPZ_RGSS_TELEMETRY'] = '0'
    ENV['MKXPZ_RGSS_VERBOSE_INPUT_TELEMETRY'] = '0'
    begin
      test['body'].call
    rescue Exception => error
      where = (error.backtrace || [])[0, 3].join(' | ')
      fx_report('FAIL', 'unexpected exception', "#{error.class}: #{error.message} at #{where}")
    end
    writer.close
    exit!(0)
  end
  writer.close
  output = reader.read
  reader.close
  Process.wait(pid)
  [output, $?]
end

def run_in_parent(test)
  $fx_out = FxWarningSink.new
  begin
    test['body'].call
  rescue Exception => error
    fx_report('FAIL', 'unexpected exception', "#{error.class}: #{error.message}")
  end
  [$fx_out.text, nil]
end

puts "Ruby #{RUBY_VERSION}#{defined?(RUBY_PATCHLEVEL) ? 'p' + RUBY_PATCHLEVEL.to_s : ''}"
$source_problems.each { |problem| record('src', 'FAIL', 'reading the scripts', problem) }
STUB_SCRIPTS.map { |name, _property| name }.each do |name|
  source = $sources[name]
  puts "source #{name}: #{source.nil? ? 'not found in the --dir folders' : source['origin']}"
end

$cases.each do |test|
  next unless $opt_only.nil? || $opt_only.include?(test['id'])
  missing = test['needs'].reject { |name| $sources.key?(name) }
  unless missing.empty?
    record(test['id'], 'FAIL', test['title'], "missing #{missing.join(', ')}")
    next
  end
  output, status = test['where'] == 'parent' ? run_in_parent(test) : run_in_child(test)
  count = collect(test['id'], output)
  if !status.nil? && status.signaled?
    record(test['id'], 'FAIL', test['title'], "the child process died with signal #{status.termsig}")
  elsif !status.nil? && status.exitstatus != 0
    record(test['id'], 'FAIL', test['title'], "the child process exited with status #{status.exitstatus}")
  elsif count.zero? && output.index("note\t").nil?
    record(test['id'], 'FAIL', test['title'], 'no checks ran')
  end
end

puts
ids = []
$results.each { |id, _kind| ids << id unless ids.include?(id) }
ids.each do |id|
  rows = $results.select { |row_id, kind| row_id == id && kind != 'note' }
  failed = rows.select { |_row_id, kind| kind == 'FAIL' }.size
  notes = $results.select { |row_id, kind| row_id == id && kind == 'note' }.size
  summary = format('%-5s %3d/%3d passed', id, rows.size - failed, rows.size)
  summary << " (#{notes} note#{notes == 1 ? '' : 's'})" if notes > 0
  puts summary
end
failed = $results.select { |_id, kind| kind == 'FAIL' }.size
total = $results.reject { |_id, kind| kind == 'note' }.size
puts
puts(failed.zero? ? "PASS (#{total} checks, Ruby #{RUBY_VERSION})" : "FAIL (#{failed} of #{total} checks, Ruby #{RUBY_VERSION})")
exit(failed.zero? ? 0 : 1)
