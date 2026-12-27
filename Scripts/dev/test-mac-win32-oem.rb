#!/usr/bin/env ruby
# Checks the OEM key tables of the Mac engine's win32_wrap.rb
# (ThirdParty/mkxp-z/scripts/preload/win32_wrap.rb) against the US-keyboard
# values of Microsoft's winuser.h (VK_OEM_*) and SDL 2's SDL_scancode.h.
#
# The file is loaded under minimal fakes of the mkxp engine pieces it touches
# (System, Graphics, Input and a Win32API class with no native backend). For
# each of the eleven OEM keys of the table it checks:
#   tables      Scancodes::WIN32, WIN2SDL and SDL (RC36), WIN32INV (RC38)
#   keystate    user32 GetAsyncKeyState sees the key through WIN2SDL
#   mapvk       user32 MapVirtualKey(vk, 0) keeps the Mac convention and
#               returns vk unchanged (also for 0xE2); see the note there
#   tounicode   user32 ToUnicode gives the US-layout character, unshifted
#               and shifted (keys and characters from the C10 table), except
#               for the KNOWN gaps listed below, which are printed but do not
#               fail the run
# plus WIN2SDL[:NO_EXISTE] == :UNKNOWN.
#
# It writes nothing outside a fresh folder it creates itself under
# $FGPLAY_TEST_TMP (default: $HOME/FGplay2Work/mac-test-work/tmp), and it
# deletes only that folder (set KEEP_FGPLAY_TEST_TMP=1 to keep it).
#
# Run: ruby Scripts/dev/test-mac-win32-oem.rb
# Exit status: 0 when every check passes, 1 otherwise.

require 'fileutils'
require 'tmpdir'

REPO = File.expand_path('../..', File.dirname(__FILE__))
WIN32_WRAP = File.join(REPO, 'ThirdParty', 'mkxp-z', 'scripts', 'preload', 'win32_wrap.rb')
abort("FAIL: missing #{WIN32_WRAP}") unless File.file?(WIN32_WRAP)

# ------------------------------------------------------------ work folder
home = ENV['HOME'].to_s
base = ENV['FGPLAY_TEST_TMP'].to_s
base = File.join(home, 'FGplay2Work', 'mac-test-work', 'tmp') if base.empty?
base = File.expand_path(base)

shared = ['/', '/tmp', '/private/tmp', '/var/tmp', '/private/var/tmp', home,
          ENV['TMPDIR'].to_s, Dir.tmpdir]
shared = shared.reject { |path| path.empty? }.map { |path| File.expand_path(path).sub(%r{/+\z}, '') }
shared << '/'
real_base = File.directory?(base) ? File.expand_path(Dir.chdir(base) { Dir.pwd }) : base
if shared.include?(base.sub(%r{/+\z}, '')) || shared.include?(real_base.sub(%r{/+\z}, ''))
  abort("FAIL: refusing to work directly in shared folder #{base}; " \
        'point FGPLAY_TEST_TMP at a folder of your own')
end

FileUtils.mkdir_p(base)
WORK_PREFIX = 'test-mac-win32-oem-'
WORK = Dir.mktmpdir(WORK_PREFIX, base)
START_DIR = Dir.pwd
at_exit do
  Dir.chdir(START_DIR) rescue nil
  if ENV['KEEP_FGPLAY_TEST_TMP'].to_s.empty? &&
     File.dirname(WORK) == base && File.basename(WORK).index(WORK_PREFIX) == 0
    FileUtils.rm_rf(WORK)
  end
end
Dir.chdir(WORK)

# ------------------------------------------------------------ engine fakes
$test_log = []
$test_key_states = Array.new(512, false)

module System
  def self.is_windows?
    false
  end

  def self.puts(*args)
    $test_log.concat(args.map { |arg| arg.to_s })
  end
end

module Graphics
  def self.update; end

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

  def self.raw_key_states
    $test_key_states
  end

  def self.press?(*_args)
    false
  end
end

# Stand-in for the engine's native Win32API: win32_wrap.rb aliases its
# initialize and call, and falls back to them only for functions it does not
# implement itself.
class Win32API
  def initialize(*_args)
    raise 'no native Win32API in this test'
  end

  def call(*_args)
    raise 'no native Win32API in this test'
  end
end

# The file picks a Spanish keyboard when the locale says "es"; force US.
ENV['LC_ALL'] = 'en_US.UTF-8'

load WIN32_WRAP

# ------------------------------------------------------------ expectations
# US keyboard.
#   VK name       VK    SDL scancode   SDL  unshifted shifted
ROWS = [
  [:OEM_1,      0xBA, :SEMICOLON,    51, ';',  ':'],
  [:OEM_PLUS,   0xBB, :EQUALS,       46, '=',  '+'],
  [:OEM_COMMA,  0xBC, :COMMA,        54, ',',  '<'],
  [:OEM_MINUS,  0xBD, :MINUS,        45, '-',  '_'],
  [:OEM_PERIOD, 0xBE, :PERIOD,       55, '.',  '>'],
  [:OEM_2,      0xBF, :SLASH,        56, '/',  '?'],
  [:OEM_3,      0xC0, :GRAVE,        53, '`',  '~'],
  [:OEM_4,      0xDB, :LEFTBRACKET,  47, '[',  '{'],
  [:OEM_5,      0xDC, :BACKSLASH,    49, "\\", '|'],
  [:OEM_6,      0xDD, :RIGHTBRACKET, 48, ']',  '}'],
  [:OEM_7,      0xDE, :APOSTROPHE,   52, "'",  '"']
]
# TC17 lists the SDL values in row order; keep the table above honest.
TC17_SDL = [51, 46, 54, 45, 55, 56, 53, 47, 49, 48, 52]

$results = []

def check(group, label, actual, expected)
  ok = (actual == expected)
  $results << [group, ok]
  line = "#{ok ? 'ok  ' : 'FAIL'} [#{group}] #{label}"
  line << " -> got #{actual.inspect}, expected #{expected.inspect}" unless ok
  puts line
  ok
end

def codepoint(char)
  char.unpack('U')[0]
end

def show(code)
  return code.inspect unless code.is_a?(Integer) && code > 0

  "#{code} (#{[code].pack('U').inspect})"
end

check('spec', 'C10 table SDL values match the TC17 list', ROWS.map { |row| row[3] }, TC17_SDL)

# ------------------------------------------------------------ tables
ROWS.each do |name, vk, scan, sdl, _plain, _shifted|
  check('tables', "WIN32[#{name.inspect}] == 0x#{'%02X' % vk}", Scancodes::WIN32[name], vk)
  check('tables', "WIN2SDL[#{name.inspect}] == #{scan.inspect}", Scancodes::WIN2SDL[name], scan)
  check('tables', "SDL[#{scan.inspect}] == #{sdl}", Scancodes::SDL[scan], sdl)
  check('tables', "WIN32INV[0x#{'%02X' % vk}] == #{name.inspect}", Scancodes::WIN32INV[vk], name)
end
check('tables', 'WIN2SDL[:NO_EXISTE] == :UNKNOWN', Scancodes::WIN2SDL[:NO_EXISTE], :UNKNOWN)
check('tables', 'WIN2SDL.default == :UNKNOWN', Scancodes::WIN2SDL.default, :UNKNOWN)
check('tables', 'WIN32INV is WIN32 inverted, no repeated VK',
      [Scancodes::WIN32INV == Scancodes::WIN32.invert, Scancodes::WIN32INV.size == Scancodes::WIN32.size],
      [true, true])
check('tables', 'no VK name for 0xE2 (VK_OEM_102)', Scancodes::WIN32INV[0xE2], nil)

# ------------------------------------------------------------ key state
get_async = Win32API.new('user32.dll', 'GetAsyncKeyState', 'i', 'i')
ROWS.each do |name, vk, _scan, sdl, _plain, _shifted|
  $test_key_states = Array.new(512, false)
  $test_key_states[sdl] = true
  $win32KeyStates = nil
  down = get_async.call(vk)
  $test_key_states = Array.new(512, false)
  $win32KeyStates = nil
  up = get_async.call(vk)
  check('keystate', "GetAsyncKeyState(0x#{'%02X' % vk}) #{name} down/up via SDL #{sdl}",
        [down, up], [0x8000, 0])
end

# ------------------------------------------------------------ MapVirtualKey
# Deliberately NOT the iOS engine's TC17 convention. On iOS, MapVirtualKey
# (vk, 0) returns the SDL scancode value (51, 46, ... and 0 for 0xE2). The
# Mac engine's MapVirtualKey is the project's own code, does not consult the
# Scancodes tables and returns the VK code unchanged; the integrator decided
# that this is outside C10, so this test pins the Mac behaviour as it is.
map_vk = Win32API.new('user32.dll', 'MapVirtualKey', 'ii', 'i')
(ROWS.map { |row| [row[0], row[1]] } + [[:VK_OEM_102, 0xE2]]).each do |name, vk|
  check('mapvk', "MapVirtualKey(0x#{'%02X' % vk}, 0) #{name} == 0x#{'%02X' % vk} (Mac: vk unchanged)",
        map_vk.call(vk, 0), vk)
end

# ------------------------------------------------------------ ToUnicode
# ToUnicode(vk, scan, key_state[256], buffer, buffer_chars, flags). The
# file reads Shift from the key-state bytes and writes UTF-16LE + NUL.
to_unicode = Win32API.new('user32.dll', 'ToUnicode', 'iippii', 'i')
plain_state = [0].pack('C') * 256
shift_state = [0].pack('C') * 256
shift_state[0x10, 1] = [0x80].pack('C') # VK_SHIFT down

# Gaps in the file's own ToUnicode code (outside C10, integrator decision):
# these do not give the US character today. They are printed as KNOWN and do
# not fail the run.  [VK, mode] => what ToUnicode gives today
KNOWN_TOUNICODE_GAPS = {
  [0xBC, 'shifted'] => "';' (Spanish-layout character)",
  [0xBE, 'shifted'] => "':' (Spanish-layout character)",
  [0xDC, 'unshifted'] => 'returns 0, no character',
  [0xDC, 'shifted'] => 'returns 0, no character'
}
$known_notes = []

ROWS.each do |name, vk, _scan, _sdl, plain, shifted|
  [[plain_state, plain, 'unshifted'], [shift_state, shifted, 'shifted']].each do |state, char, mode|
    buffer = [0].pack('C') * 8
    written = to_unicode.call(vk, 0, state, buffer, 4, 0)
    got = written == 1 ? buffer.unpack('v')[0] : nil
    label = "ToUnicode(0x#{'%02X' % vk}) #{name} #{mode} == #{char.inspect}"
    known = KNOWN_TOUNICODE_GAPS[[vk, mode]]
    if known
      if got == codepoint(char)
        line = "NOTE [tounicode] #{label} now gives the US character: update KNOWN_TOUNICODE_GAPS " \
               'in Scripts/dev/test-mac-win32-oem.rb and turn this into a normal check'
      else
        line = "KNOWN (own code, outside C10) [tounicode] #{label} -> got #{show(got)}, " \
               "returned #{written.inspect}; documented as: #{known}"
      end
      puts line
      $known_notes << line
      next
    end
    ok = check('tounicode', label, show(got), show(codepoint(char)))
    puts "       returned #{written.inspect}" unless ok
  end
end

# ------------------------------------------------------------ summary
puts
groups = []
$results.each { |group, _ok| groups << group unless groups.include?(group) }
groups.each do |group|
  rows = $results.select { |g, _ok| g == group }
  failed = rows.reject { |_g, ok| ok }.size
  puts format('%-10s %2d/%2d passed', group, rows.size - failed, rows.size)
end
puts format('%-10s %2d not checked (KNOWN gaps, see above)', 'known', $known_notes.size) unless $known_notes.empty?
failed = $results.reject { |_g, ok| ok }.size
unless $test_log.empty?
  puts
  puts 'engine log:'
  $test_log.each { |line| puts "  #{line}" }
end
puts
puts(failed.zero? ? "PASS (#{$results.size} checks)" : "FAIL (#{failed} of #{$results.size} checks)")
exit(failed.zero? ? 0 : 1)
