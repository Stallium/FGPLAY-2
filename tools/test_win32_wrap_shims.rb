#!/usr/bin/env ruby
# -*- coding: utf-8 -*-
# Unit tests for the iOS Win32 shims in scripts/preload/win32_wrap.rb and the
# Win32 entries of platform_compat.rb's `require` allow-list.
#
# Loads the real preloads in engine order (platform_compat.rb, win32_wrap.rb
# and, on Ruby >= 1.9, win32_wrap_encoding.rb) under minimal engine fakes, with
# `dl`, `fiddle`, `Win32API`, `win32ole` and `win32/*` made unavailable as they
# are on iOS. Must itself stay Ruby 1.8.7-compatible.
#
# Run: ruby ThirdParty/mkxp-z-apple-mobile/tools/test_win32_wrap_shims.rb [workdir]
# No stdlib is required, so the packaged-MRI validators
# (.build/ruby-validators/ruby18|ruby30) can run it as well.

TOOLS_DIR = File.dirname(File.expand_path(__FILE__))
PRELOAD = File.join(File.expand_path('..', TOOLS_DIR), 'scripts', 'preload')
WORK = File.expand_path(ARGV[0] || File.join(ENV['TMPDIR'] || '/tmp', "rpgmr-win32-shims-#{$$}"))
GAME = File.join(WORK, 'Game')
USERDATA = File.join(WORK, 'UserData')
MANAGED = File.join(WORK, 'State')

def mkdir_p(path)
  return if File.directory?(path)

  mkdir_p(File.dirname(path))
  Dir.mkdir(path)
end

def rm_rf(path)
  return unless File.symlink?(path) || File.exist?(path)

  if File.directory?(path) && !File.symlink?(path)
    Dir.entries(path).each do |entry|
      rm_rf(File.join(path, entry)) unless entry == '.' || entry == '..'
    end
    Dir.rmdir(path)
  else
    File.unlink(path)
  end
end

# The work folder is deleted before and after the run, so it must be one this
# test owns: missing, empty, or marked by an earlier run of this test. Any
# other folder (for example /tmp itself, a home or a shared folder passed by
# mistake) is refused before anything is deleted.
WORK_MARKER = File.join(WORK, '.rpgmr-win32-shims-workdir')
if File.symlink?(WORK) || (File.exist?(WORK) && !File.directory?(WORK))
  abort("FAIL: refusing to use #{WORK} as work folder: it is not a folder")
end
if File.directory?(WORK) && !File.file?(WORK_MARKER) &&
   !(Dir.entries(WORK) - ['.', '..']).empty?
  abort("FAIL: refusing to use #{WORK} as work folder: it is not empty " \
        'and was not created by this test')
end

rm_rf(WORK)
mkdir_p(File.join(GAME, 'Data'))
mkdir_p(USERDATA)
mkdir_p(MANAGED)
File.open(WORK_MARKER, 'w') { |file| file.write('rpgmr win32 shims test work folder') }
at_exit { rm_rf(WORK) if File.file?(WORK_MARKER) && !ENV['KEEP_WIN32_SHIM_TEST'] }

def bin(value)
  str = value.to_s.dup
  str.force_encoding('ASCII-8BIT') if str.respond_to?(:force_encoding)
  str
end

def write_bytes(path, data)
  File.open(path, 'wb') { |io| io.write(bin(data)) }
end

def read_bytes(path)
  File.open(path, 'rb') { |io| io.read }
end

GAME_INI = [
  '[Game]', 'Library=RGSS102E.dll', 'Scripts=Data\\Scripts.rxdata',
  'Title=Mi Juego', 'RTP1=Standard', '', '; comment line', '[Lang]',
  'Language = ES ', 'Quoted="  spaced  "', 'Number=42', 'Hex=0x1F', 'Neg=-7',
  'Accent=Pokémon', ''
].join("\r\n")
write_bytes(File.join(GAME, 'Game.ini'), GAME_INI)
write_bytes(File.join(GAME, 'Data', 'Config.INI'), "[Options]\nVolume=80\n")
unicode_ini = "[Main]\r\nName=Ünï\r\n"
write_bytes(File.join(GAME, 'Unicode.ini'),
            [0xFF, 0xFE].pack('C*') + bin(unicode_ini).unpack('U*').pack('v*'))

# ---------------------------------------------------------------- fakes
$test_language = 'es'
$test_width = 512
$test_height = 384
$test_log = []

module System
  def self.data_directory(*_args)
    USERDATA
  end

  def self.managed_config_dir
    MANAGED
  end

  def self.puts(*args)
    $test_log.concat(args.map { |arg| arg.to_s })
  end

  def self.is_windows?
    false
  end

  def self.user_language
    $test_language
  end

  def self.game_title
    ''
  end
end

module Graphics
  def self.width
    $test_width
  end

  def self.height
    $test_height
  end

  def self.update; end

  def self.frame_count
    $frame
  end
end

# Like the engine: each reading of the keys compares them with the one before,
# so a press counts as new in one reading only.
$frame = 0
$finger_down = false
$held = false
$new_press = false
$readings = 0
def read_keys
  $readings += 1
  $new_press = $finger_down && !$held
  $held = $finger_down
  nil
end

module Input
  def self.update
    read_keys
  end

  def self.engine_update
    read_keys
  end

  def self.raw_key_states
    {}
  end
end

unless Kernel.method_defined?(:load_data)
  Kernel.module_eval do
    def load_data(_path, *_args); end

    def save_data(_obj, _path, *_args); end
  end
end

# iOS ships none of these libraries (see .build/ios-engine libruby*-ext.a).
module Kernel
  IOS_ABSENT_LIBRARIES = %r{\A(win32api|dl|dl/.+|fiddle|fiddle/.+|win32ole|win32/.+)(\.(rb|so|bundle))?\z}i
  alias_method :rpgmr_test_host_require, :require

  def require(path)
    raise LoadError, "cannot load such file -- #{path}" if path.to_s =~ IOS_ABSENT_LIBRARIES

    rpgmr_test_host_require(path)
  end
  private :require
end

# Engine order (script-bootstrap.cpp): UTF-8 source evaluated at top level.
def load_preload(name)
  path = File.join(PRELOAD, name)
  source = read_bytes(path)
  source.force_encoding('UTF-8') if source.respond_to?(:force_encoding)
  eval(source, TOPLEVEL_BINDING, path, 1)
end

ENV.delete('MKXPZ_CERTIFIED_RUNTIME_PROFILE')
$KCODE = 'UTF8' if RUBY_VERSION < '1.9' # binding-mri.cpp sets it before preloads
Dir.chdir(GAME)
GAME_REAL = Dir.pwd
REAL_FIDDLE_BEFORE = defined?(Fiddle) ? Fiddle : nil
load_preload('platform_compat.rb')
load_preload('win32_wrap.rb')
load_preload('win32_wrap_encoding.rb') if RUBY_VERSION >= '1.9'

# ---------------------------------------------------------------- helpers
$checks = 0
$failures = 0

def normalize(value)
  value.is_a?(String) ? bin(value) : value
end

def check(label, actual, expected)
  $checks += 1
  return if normalize(actual) == normalize(expected)

  $failures += 1
  warn "FAIL: #{label}\n  expected: #{normalize(expected).inspect}\n  actual:   #{normalize(actual).inspect}"
end

def check_true(label, value)
  check(label, value ? true : false, true)
end

# Buffers as RGSS3 game code creates them (UTF-8 literals on Ruby >= 1.9).
def game_buffer(size)
  str = "\0" * size
  str.force_encoding('UTF-8') if str.respond_to?(:force_encoding)
  str
end

def cstr_of(buffer)
  raw = bin(buffer)
  cut = raw.index("\0")
  cut ? raw[0, cut] : raw
end

def wide(text)
  bin(text).unpack('U*').pack('v*') + "\0\0"
end

def unwide(buffer)
  units = bin(buffer).unpack('v*')
  cut = units.index(0)
  units = units[0, cut] if cut
  units.pack('U*')
end

def api(dll, func, import = 'p', export = 'l')
  Win32API.new(dll, func, import, export)
end

def raises?(klass)
  yield
  false
rescue klass
  true
end

GPPS = api('kernel32', 'GetPrivateProfileString', 'pppplp')
WPPS = api('kernel32', 'WritePrivateProfileString', 'pppp')
GAME_INI_PATH = '.\\Game.ini'

def ini_get(section, key, default = '', file = GAME_INI_PATH, size = 256)
  buffer = game_buffer(size)
  length = GPPS.call(section, key, default, buffer, size, file)
  [length, cstr_of(buffer), buffer]
end

# ---------------------------------------------------------------- INI reads
length, value, buffer = ini_get('Game', 'Title')
check('GetPrivateProfileString value', value, 'Mi Juego')
check('GetPrivateProfileString length', length, 8)
if buffer.respond_to?(:encoding)
  check('caller buffer keeps its encoding', buffer.encoding.to_s, 'UTF-8')
end
check('case-insensitive file/section/key', ini_get('GAME', 'title', '', 'game.INI')[1], 'Mi Juego')
rtp = game_buffer(64)
api('Kernel32.dll', 'GetPrivateProfileStringA').call('Game', 'RTP1', '', rtp, 64, GAME_INI_PATH)
check('Kernel32.dll spelling + A suffix', cstr_of(rtp), 'Standard')
check('missing key -> default without trailing blanks', ini_get('Game', 'Missing', 'Fallback   ')[0, 2], [8, 'Fallback'])
check('missing file -> default', ini_get('Game', 'Title', 'Nope', 'Absent.ini')[1], 'Nope')
check('NULL default -> empty', ini_get('Game', 'Missing', 0)[0, 2], [0, ''])
check('blanks around key/value trimmed', ini_get('Lang', 'Language')[1], 'ES')
check('matching quotes removed', ini_get('Lang', 'Quoted')[1], '  spaced  ')
check('truncated to size - 1', ini_get('Game', 'Title', '', GAME_INI_PATH, 4)[0, 2], [3, 'Mi '])
check('raw bytes copied', ini_get('Lang', 'Accent')[1], 'Pokémon')
check('size 0 writes nothing', ini_get('Game', 'Title', '', GAME_INI_PATH, 0)[0], 0)

length, value, buffer = ini_get(0, 0)
check('NULL section lists sections', bin(buffer)[0, length + 1], "Game\0Lang\0\0")
check('section list length', length, 10)
length, value, buffer = ini_get('Lang', nil)
check('NULL key lists keys', bin(buffer)[0, length + 1],
      "Language\0Quoted\0Number\0Hex\0Neg\0Accent\0\0")
length, value, buffer = ini_get(0, 0, '', GAME_INI_PATH, 7)
check('truncated list ends in two NULs', [length, bin(buffer)[0, 7]], [5, "Game\0\0\0"])

check('subdirectory, case-insensitive', ini_get('options', 'volume', '', 'data\\config.ini')[1], '80')
check('absolute path inside game root', ini_get('Game', 'Title', '', File.join(GAME_REAL, 'Game.ini'))[1], 'Mi Juego')
check('drive-letter path falls back to game root', ini_get('Game', 'Title', '', 'C:\\Games\\Foo\\Game.ini')[1], 'Mi Juego')
check('UTF-16 INI with BOM', ini_get('Main', 'Name', '', 'Unicode.ini')[1], 'Ünï')

gppi = api('kernel32', 'GetPrivateProfileInt', 'ppip', 'i')
check('GetPrivateProfileInt decimal', gppi.call('Lang', 'Number', 5, GAME_INI_PATH), 42)
check('GetPrivateProfileInt hex', gppi.call('Lang', 'Hex', 5, GAME_INI_PATH), 31)
check('GetPrivateProfileInt negative', gppi.call('Lang', 'Neg', 5, GAME_INI_PATH), -7)
check('GetPrivateProfileInt default', gppi.call('Lang', 'Nope', 5, GAME_INI_PATH), 5)
check('GetPrivateProfileInt non-numeric', gppi.call('Game', 'Title', 5, GAME_INI_PATH), 0)

gppsw = api('kernel32', 'GetPrivateProfileStringW')
wbuf = game_buffer(128)
check('GetPrivateProfileStringW length (chars)', gppsw.call(wide('Game'), wide('Title'), wide(''), wbuf, 64, wide(GAME_INI_PATH)), 8)
check('GetPrivateProfileStringW value', unwide(wbuf), 'Mi Juego')
wbuf = game_buffer(128)
gppsw.call(wide('Lang'), wide('Accent'), 0, wbuf, 64, wide(GAME_INI_PATH))
check('GetPrivateProfileStringW decodes UTF-8 file bytes', unwide(wbuf), 'Pokémon')

names = game_buffer(64)
check('GetPrivateProfileSectionNames', api('kernel32', 'GetPrivateProfileSectionNamesA').call(names, 64, GAME_INI_PATH), 10)
check('GetPrivateProfileSectionNames buffer', bin(names)[0, 11], "Game\0Lang\0\0")
pairs = game_buffer(256)
length = api('kernel32', 'GetPrivateProfileSectionA').call('Options', pairs, 256, 'Data/Config.INI')
check('GetPrivateProfileSection', bin(pairs)[0, length + 1], "Volume=80\0\0")

# ---------------------------------------------------------------- INI writes
SANDBOX_GAME_INI = File.join(MANAGED, 'win32-ini', 'game.ini')
check('WritePrivateProfileString succeeds', WPPS.call('Lang', 'Language', 'EN', GAME_INI_PATH), 1)
check('game file never modified', read_bytes(File.join(GAME, 'Game.ini')), GAME_INI)
check_true('sandbox copy created', File.file?(SANDBOX_GAME_INI))
check('read prefers sandbox copy', ini_get('Lang', 'Language')[1], 'EN')
check('other keys preserved', ini_get('Game', 'Title')[1], 'Mi Juego')
sandbox = bin(read_bytes(SANDBOX_GAME_INI))
check_true('sandbox keeps CRLF and comments', sandbox.index("\r\n; comment line\r\n[Lang]\r\nLanguage=EN\r\n"))

check('add key to a middle section', WPPS.call('game', 'Extra', 'x y', GAME_INI_PATH), 1)
check('added key readable', ini_get('Game', 'Extra')[1], 'x y')
sandbox = bin(read_bytes(SANDBOX_GAME_INI))
check_true('added key stays inside its section', sandbox.index('Extra=x y') < sandbox.index('[Lang]'))
check('new section', WPPS.call('Fresh', 'Key', 'Val', GAME_INI_PATH), 1)
check('new section readable', ini_get('Fresh', 'Key')[1], 'Val')
check('delete key (NULL value)', WPPS.call('Game', 'Extra', 0, GAME_INI_PATH), 1)
check('deleted key -> default', ini_get('Game', 'Extra', 'gone')[1], 'gone')
check('delete section (NULL key)', WPPS.call('Fresh', 0, 0, GAME_INI_PATH), 1)
length, value, buffer = ini_get(0, 0)
check('deleted section not listed', bin(buffer)[0, length + 1], "Game\0Lang\0\0")
check('flush form (all NULL) returns 0', WPPS.call(0, 0, 0, GAME_INI_PATH), 0)
check('WritePrivateProfileStringW', api('kernel32', 'WritePrivateProfileStringW').call(wide('Lang'), wide('Wide'), wide('Ñandú'), wide(GAME_INI_PATH)), 1)
check('wide write read back as UTF-8', ini_get('Lang', 'Wide')[1], 'Ñandú')
check('game file still untouched', read_bytes(File.join(GAME, 'Game.ini')), GAME_INI)

check('new INI file goes to the sandbox', WPPS.call('Opt', 'A', '1', 'Options.ini'), 1)
check_true('no file created in the game folder', !File.exist?(File.join(GAME, 'Options.ini')))
check('sandbox-only file readable', ini_get('Opt', 'A', '', 'options.ini')[1], '1')
settings = File.join(USERDATA, 'settings.ini')
check('save-directory INI written in place', WPPS.call('S', 'K', 'V', settings), 1)
check_true('in-place file exists', File.file?(settings))
check('in-place file readable', ini_get('S', 'K', '', settings)[1], 'V')
write_bytes(settings, "[S]\r\nK=Changed outside\r\n")
check('external edits invalidate the cache', ini_get('S', 'K', '', settings)[1], 'Changed outside')

wps = api('kernel32', 'WriteProfileString', 'ppp')
check('WriteProfileString (font registration)', wps.call('Fonts', 'Power Green (TrueType)', 'pkmnfont.ttf'), 1)
pbuf = game_buffer(64)
api('kernel32', 'GetProfileString').call('Fonts', 'Power Green (TrueType)', '', pbuf, 64)
check('GetProfileString reads win.ini sandbox', cstr_of(pbuf), 'pkmnfont.ttf')
check('GetProfileInt default', api('kernel32', 'GetProfileIntA').call('Fonts', 'Missing', 9), 9)

# ---------------------------------------------------------------- metrics
metrics = api('user32', 'GetSystemMetrics', 'i', 'i')
check('SM_CXSCREEN', metrics.call(0), 512)
check('SM_CYSCREEN', metrics.call(1), 384)
check('SM_CXFULLSCREEN', metrics.call(16), 512)
check('SM_CYFULLSCREEN', metrics.call(17), 384)
check('SM_CYCAPTION (no chrome)', metrics.call(4), 0)
check('unknown metric', metrics.call(999), 0)
$test_width = 0
$test_height = nil
check('metrics never 0 before Graphics is ready', [metrics.call(0), metrics.call(1)], [640, 480])
$test_width = 512
$test_height = 384

# Pokemon Uranium's pbConfigureFullScreen (ZeroDivisionError with 0 metrics).
fullscreen_ok = begin
  width = metrics.call(0)
  height = metrics.call(1)
  factor = [(width / 512).floor, (height / 384).floor].min
  offset = (width - 512 * factor) / (2 * factor)
  factor == 1 && offset.zero?
rescue ZeroDivisionError
  false
end
check_true('fullscreen factor computable', fullscreen_ok)

rect = [0, 0, 0, 0].pack('l4')
check('GetWindowRect result', api('user32', 'GetWindowRect').call(42, rect), 1)
check('GetWindowRect rect', rect.unpack('l4'), [0, 0, 512, 384])
rect = [0, 0, 0, 0].pack('l4')
check('GetClientRect any handle', api('user32', 'GetClientRect').call(0, rect), 1)
check('GetClientRect rect', rect.unpack('l4'), [0, 0, 512, 384])
check('SetWindowPos', api('user32', 'SetWindowPos').call(42, 0, 0, 0, 640, 480, 0), 1)
check('MoveWindow', api('user32', 'MoveWindow').call(42, 0, 0, 640, 480, 1), 1)
check('ShowWindow', api('user32', 'ShowWindow').call(42, 9), 1)
check('SetWindowLong returns previous style', api('user32', 'SetWindowLong').call(42, -16, 0), 0x14CA0000)
check('GetWindowLong sees the new style', api('user32', 'GetWindowLongA').call(42, -16), 0)
check('SetWindowLongA again', api('user32', 'SetWindowLongA').call(42, -16, 0x14CA0000), 0)
title = game_buffer(64)
check('GetWindowText defaults to Game.ini title', api('user32', 'GetWindowTextA').call(42, title, 64), 8)
check('GetWindowText value', cstr_of(title), 'Mi Juego')
check('SetWindowTextA', api('user32', 'SetWindowTextA').call(42, 'Hola'), 1)
title = game_buffer(64)
api('user32', 'GetWindowTextA').call(42, title, 64)
check('GetWindowText after SetWindowText', cstr_of(title), 'Hola')
check('GetDeviceCaps HORZRES', api('gdi32', 'GetDeviceCaps').call(1, 8), 512)
check('GetDeviceCaps LOGPIXELSY', api('gdi32', 'GetDeviceCaps').call(1, 90), 96)
check('GetDC', api('user32', 'GetDC').call(42), 1)
check('ReleaseDC', api('user32', 'ReleaseDC').call(42, 1), 1)
check('AddFontResource', api('gdi32', 'AddFontResource').call('Fonts/x.ttf'), 1)
check('AddFontResourceExA', api('gdi32', 'AddFontResourceExA').call('Fonts/x.ttf', 0x10, 0), 1)
check('SendMessage', api('user32', 'SendMessage').call(0xFFFF, 0x1D, 0, 0), 0)
check('PostMessage', api('user32', 'PostMessage').call(0xFFFF, 0x1D, 0, 0), 1)
check('PeekMessage', api('user32', 'PeekMessage').call(game_buffer(28), 0, 0, 0, 1), 0)

# ---------------------------------------------------------------- locale
def langid
  Win32API_Impl::RpgmrLocale.reset!
  api('kernel32', 'GetUserDefaultLangID', '', 'i').call
end

def geoid
  Win32API_Impl::RpgmrLocale.reset!
  api('kernel32', 'GetUserGeoID', 'l', 'i').call(16)
end

saved_env = {}
%w[LC_ALL LC_MESSAGES LANG].each do |name|
  saved_env[name] = ENV[name]
  ENV.delete(name)
end
$test_language = 'es'
check('LangID es', langid, 0x0C0A)
check('primary language (Essentials & 0x3FF)', langid & 0x3FF, 0x0A)
check('GeoID es', geoid, 217)
check('GetUserDefaultUILanguage', api('kernel32', 'GetUserDefaultUILanguage').call, 0x0C0A)
check('GetSystemDefaultLangID', api('kernel32', 'GetSystemDefaultLangID').call, 0x0C0A)
check('GetUserDefaultLCID', api('kernel32', 'GetUserDefaultLCID').call, 0x0C0A)
[['en', 0x0409, 244], ['ja', 0x0411, 122], ['fr', 0x040C, 84], ['de', 0x0407, 94],
 ['it', 0x0410, 118], ['pt', 0x0416, 32], ['pt-PT', 0x0816, 193],
 ['en_GB', 0x0809, 242]].each do |entry|
  $test_language = entry[0]
  check("LangID #{entry[0]}", langid, entry[1])
  check("GeoID #{entry[0]}", geoid, entry[2])
end
$test_language = 'xx'
check('unknown language -> Spanish', langid, 0x0C0A)
ENV['LANG'] = 'fr_CA.UTF-8'
check('POSIX locale fallback', langid, 0x0C0C)
check('POSIX region GeoID', geoid, 39)
saved_env.each do |name, env_value|
  if env_value
    ENV[name] = env_value
  else
    ENV.delete(name)
  end
end
$test_language = 'es'
Win32API_Impl::RpgmrLocale.reset!

# ---------------------------------------------------------------- user/registry
# Pokemon Essentials pbGetUserName.
user_api = api('advapi32.dll', 'GetUserName', 'pp', 'i')
size = [100].pack('V')
buffer = "\0" * 100
# No Windows account: fails so Essentials suggests one of its own names.
check('GetUserName fails', user_api.call(buffer, size), 0)
check('GetUserName leaves the buffer empty', buffer.gsub(/\0/, ''), '')
wbuffer = "\0" * 64
check('GetUserNameW fails', api('advapi32', 'GetUserNameW').call(wbuffer, [32].pack('V')), 0)
key = "\xFF\xFF\xFF\xFF"
check('RegOpenKeyExA -> ERROR_FILE_NOT_FOUND',
      api('advapi32', 'RegOpenKeyExA', 'lpiip', 'i').call(0x80000001, 'Control Panel\\International', 0, 0x20019, key), 2)
check('RegOpenKeyExA clears the handle', key.unpack('V')[0], 0)
check('RegQueryValueExA -> ERROR_FILE_NOT_FOUND', api('advapi32', 'RegQueryValueExA', 'lpppp', 'i').call(0, 'Locale', 0, "\0" * 4, "\0" * 4, [4].pack('V')), 2)
check('RegCloseKey', api('advapi32', 'RegCloseKey', 'l', 'i').call(0), 0)

# ---------------------------------------------------------------- shell folders
# Opt-in path (win32_known_folders=1): the save directory is reported.
FGPLAY_LAUNCH_FLAGS['win32_known_folders'] = '1'
Win32API_Impl::RpgmrPaths.reset!
folder = game_buffer(260)
check('SHGetFolderPathA S_OK', api('shell32', 'SHGetFolderPathA').call(0, 0x1A, 0, 0, folder), 0)
check('SHGetFolderPathA -> save directory', cstr_of(folder), USERDATA)
folder = game_buffer(260)
check('SHGetSpecialFolderPathA TRUE', api('shell32', 'SHGetSpecialFolderPath').call(0, folder, 5, 0), 1)
check('SHGetSpecialFolderPathA path', cstr_of(folder), USERDATA)
wfolder = game_buffer(520)
api('shell32', 'SHGetFolderPathW').call(0, 0x1A, 0, 0, wfolder)
check('SHGetFolderPathW path', unwide(wfolder), USERDATA)

# Pokemon Essentials v17 getKnownFolder + getUnicodeString.
def essentials_unicode_string(addr)
  return '' if addr == 0

  rtl = Win32API.new('kernel32', 'RtlMoveMemory', 'pii', 'i')
  ret = String.new
  data = 'xx'
  index = addr
  guard = 0
  loop do
    rtl.call(data, index, 2)
    codepoint = data.unpack('v')[0]
    break if codepoint == 0 || (guard += 1) > 4096

    index += 2
    ret << [codepoint].pack('U')
  end
  ret
end

guid = [0x4c5c32ff, 0xbb9d, 0x43b0, 0xb5, 0xb4, 0x2d, 0x72, 0xe5, 0x4e, 0xaa, 0xa4].pack('VvvC*')
pointer = "\0" * 4
check('SHGetKnownFolderPath S_OK', api('shell32.dll', 'SHGetKnownFolderPath', 'pllp', 'i').call(guid, 0, 0, pointer), 0)
address = pointer.unpack('V')[0]
check_true('SHGetKnownFolderPath returns a pointer', address != 0)
check('known folder read through RtlMoveMemory', essentials_unicode_string(address), USERDATA)
check('lstrlenW on the pointer', api('kernel32', 'lstrlenW').call(address), USERDATA.unpack('U*').length)
if RUBY_VERSION >= '1.9'
  out = game_buffer(512)
  count = api('kernel32', 'WideCharToMultiByte').call(65_001, 0, address, -1, out, 512, 0, 0)
  check('WideCharToMultiByte reads the pointer', cstr_of(out[0, count]), USERDATA)
end
check('CoTaskMemFree', api('ole32.dll', 'CoTaskMemFree', 'i', '').call(address), 0)
untouched = 'xx'
api('kernel32', 'RtlMoveMemory', 'pii', 'i').call(untouched, address, 2)
check('freed/unknown addresses are not invented', untouched, 'xx')

# Default: every game keeps its saves in the UserData root.
FGPLAY_LAUNCH_FLAGS.delete('win32_known_folders')
Win32API_Impl::RpgmrPaths.reset!
folder = game_buffer(260)
check('legacy layout: SHGetFolderPathA still S_OK', api('shell32', 'SHGetFolderPathA').call(0, 0x1A, 0, 0, folder), 0)
check('legacy layout: buffer untouched', cstr_of(folder), '')
pointer = "\0" * 4
api('shell32', 'SHGetKnownFolderPath').call(guid, 0, 0, pointer)
check('legacy layout: no known-folder pointer', pointer.unpack('V')[0], 0)
check('legacy layout: SHGetSpecialFolderPath FALSE', api('shell32', 'SHGetSpecialFolderPathA').call(0, game_buffer(260), 5, 0), 0)

ENV['MKXPZ_CERTIFIED_RUNTIME_PROFILE'] = 'pokemon_uranium'
Win32API_Impl::RpgmrPaths.reset!
check_true('certified profile keeps previous layout', Win32API_Impl::RpgmrPaths.known_folder.nil?)
ENV['MKXPZ_CERTIFIED_RUNTIME_PROFILE'] = 'generic_essentials_v1'
Win32API_Impl::RpgmrPaths.reset!
check_true('generic profile keeps saves in the UserData root', Win32API_Impl::RpgmrPaths.known_folder.nil?)
FGPLAY_LAUNCH_FLAGS['win32_known_folders'] = '1'
Win32API_Impl::RpgmrPaths.reset!
check('launch flag opts in to the save directory', Win32API_Impl::RpgmrPaths.known_folder, USERDATA)
FGPLAY_LAUNCH_FLAGS.delete('win32_known_folders')
ENV.delete('MKXPZ_CERTIFIED_RUNTIME_PROFILE')
Win32API_Impl::RpgmrPaths.reset!

module_file = game_buffer(260)
length = api('kernel32', 'GetModuleFileName', 'lpl', 'l').call(0, module_file, 260)
check('GetModuleFileName', cstr_of(module_file), File.join(GAME_REAL, 'Game.exe'))
check('GetModuleFileName length', length, cstr_of(module_file).length)

# ---------------------------------------------------------------- dialogs/memory
$test_log = []
box = api('user32', 'MessageBoxA', 'lppl', 'i')
check('MessageBoxA MB_OK -> IDOK', box.call(0, 'Texto', 'Titulo', 0), 1)
check_true('MessageBox without engine dialog is logged', $test_log.join("\n").index("Titulo\n\nTexto"))
check('MB_YESNO -> default IDYES', box.call(0, 'q', 't', 4), 6)
check('MB_YESNO|MB_DEFBUTTON2 -> IDNO', box.call(0, 'q', 't', 0x104), 7)
check('MB_OKCANCEL -> IDOK', box.call(0, 'q', 't', 1), 1)
$msgbox_calls = []
module Kernel
  def self.msgbox(*args)
    $msgbox_calls << args.join
  end
end
check('MessageBoxW', api('user32', 'MessageBoxW').call(0, wide('Ñu'), wide('Aviso'), 0x40), 1)
check('MessageBox routes to the engine msgbox', $msgbox_calls, ["Aviso\n\nÑu"])
class << Kernel
  remove_method :msgbox
end

destination = game_buffer(8)
source = [1, 0xFFFFFFFF].pack('V2')
api('kernel32', 'RtlMoveMemory', 'ppi', 'i').call(destination, source, 8)
check('RtlMoveMemory copies between strings', destination.unpack('V2'), [1, 0xFFFFFFFF])
partial = game_buffer(4)
api('ntdll', 'RtlMoveMemory').call(partial, 'abcd', 2)
check('RtlMoveMemory through ntdll copies only length bytes', partial, "ab\0\0")
if destination.respond_to?(:encoding)
  check('RtlMoveMemory keeps the destination encoding', destination.encoding.to_s, 'UTF-8')
end
untouched = 'rgba' * 4
api('kernel32', 'RtlMoveMemory', 'pii', 'i').call(untouched, 0x12345678, 16)
check('RtlMoveMemory from a real process address stays a no-op', untouched, 'rgba' * 4)

# ---------------------------------------------------------------- joystick
# Edición Sombría's gamepad reader: anything but 0 means "no joystick".
joyinfo = [52, 0xFF].pack('VV') + "\0" * 44
check('joyGetPosEx -> JOYERR_UNPLUGGED', api('winmm', 'joyGetPosEx', 'ip', 'i').call(0, joyinfo), 167)
check('joyGetPosEx leaves the JOYINFOEX alone', joyinfo.unpack('V2'), [52, 0xFF])
check('joyGetPos -> JOYERR_UNPLUGGED', api('winmm.dll', 'joyGetPos', 'ip', 'i').call(0, "\0" * 16), 167)

# ---------------------------------------------------------------- library names
# LoadLibrary takes a path or a bare name: a game that first loads
# "./rubyscreen.dll" and later "rubyscreen.dll" uses the same shim both times.
swap = api('./rubyscreen.dll', 'SwapRgb', 'pi', '')
take = api('rubyscreen.dll', 'TakeScreenshot', 'p', 'i')
check('"./x.dll" keeps the shim', swap.instance_variable_get(:@mkxp_wrap_impl).class.name,
      'Win32API_Impl::Rubyscreen::SwapRgb')
check('then "x.dll" keeps the shim', take.instance_variable_get(:@mkxp_wrap_impl).class.name,
      'Win32API_Impl::Rubyscreen::TakeScreenshot')
check('Windows folder path maps to the shim', rpgmr_win32_constant_name('C:\\Windows\\kernel32.dll'), 'Kernel32')
check('different library keeps its own name', rpgmr_win32_constant_name('RGSS Linker.dll'), 'RGSSLinker')

# ---------------------------------------------------------------- require
%w[dl dl/import Win32API win32api Win32API.so fiddle fiddle/import win32ole win32/registry].each do |feature|
  result = begin
    require(feature)
  rescue LoadError => e
    e
  end
  check("require '#{feature}' does not abort", result.is_a?(LoadError), false)
end
check_true("unrelated missing require still raises", raises?(LoadError) { require 'rpgmr_definitely_missing_library' })

module TestUser32
  extend DL::Importer
  dlload 'user32'
  typealias 'HWND', 'void*'
  extern 'int GetSystemMetrics(int)'
  extern 'int MessageBoxA(HWND, LPCSTR, LPCSTR, UINT)'
  POINT = struct(['long x', 'long y'])
end
check_true('DL::Importer struct declarations load',
           !TestUser32::POINT.nil? && !raises?(StandardError) { TestUser32::POINT.malloc.x })
check('DL::Importer extern', TestUser32.GetSystemMetrics(0), 512)
check('DL::Importer Ruby 1.8 lower-camel name', TestUser32.getSystemMetrics(1), 384)
check('DL::Importer [] lookup', TestUser32['GetSystemMetrics'].call(1), 384)

module TestKernel32
  extend DL::Importable
  dlload 'kernel32.dll', 'user32.dll'
  extern 'unsigned short GetUserDefaultLangID()'
  extern 'int GetSystemMetrics(int)'
end
check('DL::Importable (Ruby 1.8)', TestKernel32.getUserDefaultLangID, 0x0C0A)
check('importer picks the library that has the shim', TestKernel32.GetSystemMetrics(0), 512)
check('platform_compat DL::CFunc', DL::CFunc.new('GetSystemMetrics').call(0), 512)

fiddle = defined?(Fiddle) ? Fiddle : nil
if REAL_FIDDLE_BEFORE.nil?
  check('require fiddle publishes the shim', fiddle, Win32API_Impl::RpgmrFiddle)
else
  warn 'NOTE: host Ruby preloaded a native Fiddle; testing the shim module directly'
  fiddle = Win32API_Impl::RpgmrFiddle
end
function = fiddle::Function.new(fiddle.dlopen('user32')['GetSystemMetrics'],
                                [fiddle::TYPE_INT], fiddle::TYPE_INT)
check('Fiddle::Function dispatches to the shim', function.call(1), 384)
fiddle_importer = Module.new
fiddle_importer.extend(fiddle::Importer)
fiddle_importer.dlload('kernel32')
fiddle_importer.extern('int GetUserGeoID(int)')
check('Fiddle::Importer extern', fiddle_importer.GetUserGeoID(16), 217)
check('unknown Fiddle symbol -> 0', fiddle::Function.new(0, [], 0).call, 0)

# ---------------------------------------------------------------- keyboard state
# As on Windows, the high bit says whether a key is held and the low one flips on each
# press; some games only look at that change.
$held_keys = []
def Input.asyncKeyState(code)
  $held_keys.include?(code) ? 0x8000 : 0
end
KEYBOARD_STATE = api('user32', 'GetKeyboardState', 'p', 'i')
def keyboard_byte(code)
  buffer = [0] * 256
  check('GetKeyboardState succeeds', KEYBOARD_STATE.call(buffer), 1)
  buffer[code]
end
check('a key never pressed reads 0', keyboard_byte(0x41), 0)
$held_keys = [0x41]
check('first press: held, low bit flips', keyboard_byte(0x41), 0x81)
check('still held: the low bit stays', keyboard_byte(0x41), 0x81)
$held_keys = []
check('released: the low bit stays', keyboard_byte(0x41), 0x01)

# A game that asks Windows for a key in every frame of its map, after its own
# Input.update. The finger may land between the two: the press must still be
# new for the next Input.update. Reading the keys again for the question used
# to take it away.
ASYNC_KEY = api('user32', 'GetAsyncKeyState', 'i', 'i')
def presses_seen(update)
  seen = 0
  10.times do
    [false, true, true, false].each do |down|
      $frame += 1
      Input.__send__(update)
      seen += 1 if $new_press
      $finger_down = down
      ASYNC_KEY.call(0x31)
    end
  end
  seen
end
check('no press is lost to a game that also asks Windows', presses_seen(:update), 10)
check('nor when FGplay reads the keys for the game', presses_seen(:engine_update), 10)
$readings = 0
5.times { ASYNC_KEY.call(0x31) }
check('the same frame is never read twice', $readings, 0)
$frame += 1
ASYNC_KEY.call(0x31)
check('a question before Input.update leaves the reading to it', $readings, 0)

# A menu that never calls Input.update (Africanvs' language selector) lives on
# those questions: one reading per frame, however many keys it asks for.
$readings = 0
6.times do
  $frame += 1
  256.times { |code| ASYNC_KEY.call(code) }
end
check('a game that only asks Windows gets one reading per frame', $readings, 6)
# Loading a save can set the counter back; the questions go on being answered.
$frame = 1
$readings = 0
3.times { $frame += 1; ASYNC_KEY.call(0x31) }
check('also after the frame counter goes back', $readings, 3)

# iOS owns the letters while a text box is open. Opening and closing it is not a press.
module RunnerRuby18TextInputCompat
  TEXT_NAVIGATION_KEY_CODES = [0x0D, 0x25].freeze
  class << self
    attr_accessor :typing
    def text_input_active?; typing; end
    def suppress_raw_key?(code); typing && !TEXT_NAVIGATION_KEY_CODES.include?(code); end
  end
end
RunnerRuby18TextInputCompat.typing = true
$held_keys = [0x41, 0x0D]
check('text box open: letters belong to iOS', keyboard_byte(0x41), 0x01)
check('text box open: Enter still reaches the game', keyboard_byte(0x0D), 0x81)
check('text box open: Enter still held', keyboard_byte(0x0D), 0x81)
RunnerRuby18TextInputCompat.typing = false
$held_keys = []
check('text box closed: no press appears', [keyboard_byte(0x41), keyboard_byte(0x0D)], [0x01, 0x01])
$held_keys = [0x41]
check('second press: held, low bit flips back', keyboard_byte(0x41), 0x80)
$held_keys = []

# ---------------------------------------------------------------- summary
if $failures.zero?
  puts "PASS #{$checks} checks (Ruby #{RUBY_VERSION})"
else
  warn "#{$failures} of #{$checks} checks FAILED (Ruby #{RUBY_VERSION})"
  exit 1
end
