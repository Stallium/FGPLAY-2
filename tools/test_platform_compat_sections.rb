#!/usr/bin/env ruby
# -*- coding: utf-8 -*-
# Behaviour tests for the compatibility sections of platform_compat.rb
# ($joiplay, $DEBUG, Graphics::PlaneSpeedUp, set_loop_points, the Windows
# environment, Float operators, DL, network requires) and for the OEM key
# entries of win32_wrap.rb. Acceptance cases TC1-TC17.
#
# Run: ruby tools/test_platform_compat_sections.rb SCENARIO WORKDIR
#   main             engine-order load of platform_compat.rb + win32_wrap.rb
#   env-clean        TC6: no Windows variable set (run with a minimal env)
#   env-preexisting  TC7: TEMP=/otra and an empty USERNAME are kept
#   env-no-data-dir  TC8: System.data_directory fails
#   plane-predefined TC4: a Graphics::PlaneSpeedUp defined earlier wins
#   game-constants   constants the game's own scripts define are a NameError
# Scripts/ios-engine/test-compat-scripts.py runs every scenario with the
# environment each one needs, on every Ruby the engine ships. Must itself stay
# Ruby 1.8.7-compatible and use no stdlib.

SCENARIO = ARGV[0] || 'main'
TOOLS_DIR = File.dirname(File.expand_path(__FILE__))
PRELOAD = File.join(File.expand_path('..', TOOLS_DIR), 'scripts', 'preload')
WORK = File.expand_path(ARGV[1] || File.join(ENV['TMPDIR'] || '/tmp', "fgplay-compat-c-#{$$}"))
USERDATA = File.join(WORK, 'UserData')
MANAGED = File.join(WORK, 'State')

def mkdir_p(path)
  return if File.directory?(path)

  mkdir_p(File.dirname(path))
  Dir.mkdir(path)
end

mkdir_p(File.join(WORK, 'Game'))
mkdir_p(MANAGED)

$checks = 0
$failures = 0

def check(label, actual, expected)
  $checks += 1
  return if actual == expected

  $failures += 1
  warn "FAIL [#{SCENARIO}] #{label}\n  expected: #{expected.inspect}\n  actual:   #{actual.inspect}"
end

def check_true(label, value)
  check(label, value ? true : false, true)
end

def raises?(klass)
  yield
  false
rescue klass
  true
end

# Warnings that come from these sections. platform_compat.rb also redefines
# exit!, system, const_missing, require... on purpose; those are not ours to
# judge here.
OTHER_PLATFORM_WARNINGS = /discarding old (exit!|system|exec|fork|spawn|const_missing|require)|previous definition of require/

def section_warnings(text)
  text.scan(/warning: .*/).reject { |line| line =~ OTHER_PLATFORM_WARNINGS }
end

# The engine's patched Ruby 3.1 lets explicit receivers reach private methods
# (RGSS scripts rely on it); visibility checks only make sense elsewhere.
class VisibilityProbe
  private

  def hidden; end
end
PRIVATE_ENFORCED = raises?(NoMethodError) { VisibilityProbe.new.hidden }

# Collects everything Ruby writes to $stderr (warnings included).
class StderrRecorder
  attr_reader :text

  def initialize
    @text = ''
  end

  def write(*parts)
    parts.each { |part| @text << part.to_s }
    parts.length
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

  def sync=(_value); end

  def sync
    true
  end
end

# ---------------------------------------------------------------- fake engine
$fake_log = []
$fake_data_directory = USERDATA
$fake_data_directory = '/datos/UD' if SCENARIO == 'env-clean'

module System
  def self.data_directory(*_args)
    raise 'data directory unavailable' if $fake_data_directory.nil?

    $fake_data_directory
  end

  def self.managed_config_dir
    MANAGED
  end

  def self.puts(*args)
    $fake_log.concat(args.map { |arg| arg.to_s })
  end

  def self.is_windows?
    false
  end

  def self.user_language
    'es'
  end

  def self.game_title
    ''
  end
end
$fake_data_directory = nil if SCENARIO == 'env-no-data-dir'

module Graphics
  PlaneSpeedUp = true if SCENARIO == 'plane-predefined'

  def self.width
    512
  end

  def self.height
    384
  end

  def self.update; end

  def self.frame_count
    0
  end
end

module Input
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

# Libraries iOS does not ship: Win32 FFI and the network stack.
module Kernel
  FAKE_ABSENT_LIBRARIES = %r{\A(win32api|dl|dl/.+|fiddle|fiddle/.+|win32ole|win32/.+|socket|openssl|resolv|net/.+|discordrb|digest)(\.(rb|so|bundle))?\z}i
  alias_method :fgplay_test_host_require, :require

  def require(path)
    raise LoadError, "cannot load such file -- #{path}" if path.to_s =~ FAKE_ABSENT_LIBRARIES

    fgplay_test_host_require(path)
  end
  private :require
end

def load_preload(name)
  path = File.join(PRELOAD, name)
  source = File.open(path, 'rb') { |io| io.read }
  source.force_encoding('UTF-8') if source.respond_to?(:force_encoding)
  eval(source, TOPLEVEL_BINDING, path, 1)
end

ENV.delete('MKXPZ_CERTIFIED_RUNTIME_PROFILE')
SOCKET_CLASSES_BEFORE = [:TCPSocket, :UDPSocket, :BasicSocket].map { |name| Object.const_defined?(name) }
$KCODE = 'UTF8' if RUBY_VERSION < '1.9'
Dir.chdir(File.join(WORK, 'Game'))

# ---------------------------------------------------------------- scenarios
case SCENARIO
when 'main'
  $DEBUG = true # TC3: the binding may have set it from a `debug` argument
  $VERBOSE = true
  recorder = StderrRecorder.new
  real_stderr = $stderr
  $stderr = recorder
  begin
    load_preload('platform_compat.rb')
  ensure
    $stderr = real_stderr
    $VERBOSE = false
  end
  check('the compatibility sections load without warnings', section_warnings(recorder.text), [])

  # TC1: no launch-flag file -> the mobile signal is on (a real boolean).
  check('$joiplay defaults to true', $joiplay, true)

  # TC3
  check('$DEBUG forced to false', $DEBUG, false)

  # TC4 (first half)
  check('Graphics::PlaneSpeedUp defined as false', Graphics::PlaneSpeedUp, false)

  # TC5
  check('set_loop_points without arguments', set_loop_points, nil)
  check('set_loop_points(10, 20)', set_loop_points(10, 20), nil)
  check('set_loop_points with any arguments', set_loop_points(1, 2, :x, nil), nil)
  check('Kernel.set_loop_points(5)', Kernel.set_loop_points(5), nil)
  check_true('set_loop_points is a private instance method', Kernel.private_method_defined?(:set_loop_points))
  if PRIVATE_ENFORCED
    check_true('explicit receiver hits a private method', raises?(NoMethodError) { Object.new.set_loop_points(1) })
  end
  audio_handler = Class.new do
    def set_loop_points(start, finish)
      [start, finish]
    end
  end
  check('a class keeps its own set_loop_points', audio_handler.new.set_loop_points(3, 4), [3, 4])

  # TC10
  check('2.0 ^ 3', 2.0 ^ 3, 8.0)
  check('9.0 ^ 0.5', 9.0 ^ 0.5, 3.0)
  check('1.5 << 2', 1.5 << 2, 6.0)
  check('1.0 << -1', 1.0 << -1, 0.5)
  check('8.0 >> 2', 8.0 >> 2, 2.0)
  check('8.0 >> -1', 8.0 >> -1, 16.0)
  check('Float shifts stay Float', [(8.0 >> 2).class, (1.0 << 3).class], [Float, Float])
  check('Integer ^ untouched', 5 ^ 3, 6)
  check('Integer << untouched', 1 << 3, 8)
  check('Integer >> untouched', 16 >> 2, 4)

  # RC12/RC13 in whatever environment the runner gave us.
  check_true('TEMP is an existing directory', ENV['TEMP'] && File.directory?(ENV['TEMP']))
  check_true('TMP is an existing directory', ENV['TMP'] && File.directory?(ENV['TMP']))
  %w[APPDATA LOCALAPPDATA SystemRoot windir].each do |name|
    check_true("#{name} is set", ENV[name].is_a?(String))
  end

  # TC14, before win32_wrap.rb exists (RC27): no Win32API yet -> 0.
  check_true('DL is a module after platform_compat', DL.instance_of?(Module))
  early = DL::CFunc.new('GetSystemMetrics')
  check('CFunc before Win32API exists', DL::CFunc.new('GetSystemMetrics').call(0), 0)

  load_preload('win32_wrap.rb')
  load_preload('win32_wrap_encoding.rb') if RUBY_VERSION >= '1.9'

  check('DL.dlopen(user32.dll)[name]', DL.dlopen('user32.dll')['GetSystemMetrics'], 'GetSystemMetrics')
  check('DL.dlopen(KERNEL32.DLL)[name]', DL.dlopen('KERNEL32.DLL')['GetCurrentThreadId'], 'GetCurrentThreadId')
  check('DL.dlopen(full path)[name]', DL.dlopen('C:\\Windows\\System32\\USER32.DLL')['x'], 'x')
  check('DL.dlopen(anything)[name]', DL.dlopen('x')['LoQueSea'], 'LoQueSea')
  check_true('DL.dlopen without arguments', !raises?(StandardError) { DL.dlopen })
  check('two-argument handle lookup (Ruby 1.8 form)', DL.dlopen('user32')['GetSystemMetrics', 'IL'], 'GetSystemMetrics')
  check('CFunc GetSystemMetrics(0)', DL::CFunc.new('GetSystemMetrics').call(0), 512)
  check('CFunc GetSystemMetrics(1)', DL::CFunc.new('GetSystemMetrics').call(1), 384)
  check('CFunc made before win32_wrap resolves later', early.call(1), 384)
  check('CFunc through a dlopen handle', DL::CFunc.new(DL.dlopen('user32')['GetSystemMetrics'], 'IL').call(0), 512)
  check('CFunc with a missing function', DL::CFunc.new('FuncionQueNoExiste').call(1), 0)
  check('CFunc with a missing function, no arguments', DL::CFunc.new('NoExiste').call, 0)
  check('CFunc falls back to kernel32 (RC30)', DL::CFunc.new('GetCurrentThreadId').call, 1)
  check('CFunc third argument ignored (RC29)', DL::CFunc.new('GetSystemMetrics', 'IL', 'GetSystemMetrics').call(0), 512)
  check('CFunc#to_s', DL::CFunc.new('Abc').to_s, 'Abc')
  check('CFunc#to_str', 'x' + DL::CFunc.new('Abc'), 'xAbc')
  check_true('win32_wrap extended DL with Importer', DL.const_defined?(:Importer))

  # TC15
  features_before = $LOADED_FEATURES.dup
  first = begin
    require 'socket'
  rescue LoadError => e
    e
  end
  check("require 'socket' answers false", first, false)
  check_true("socket.rb recorded as loaded", $LOADED_FEATURES.include?('socket.rb'))
  check("second require 'socket'", (require 'socket'), false)
  %w[net/http openssl discordrb].each do |feature|
    result = begin
      require feature
    rescue LoadError => e
      e
    end
    check("require '#{feature}' answers false", result, false)
  end
  check_true('net/http recorded with .rb', $LOADED_FEATURES.include?('net/http.rb'))
  string_like = Object.new
  def string_like.to_str
    'resolv'
  end

  def string_like.to_s
    'resolv'
  end
  check('require of a String-convertible object', (begin; require(string_like); rescue LoadError => e; e; end), false)
  check_true('missing library outside the list still raises',
             raises?(LoadError) { require 'una_biblioteca_inexistente' })
  check_true('a listed name is matched exactly, not by prefix',
             raises?(LoadError) { require 'socketry_missing_library' })
  check_true("'Socket' (other case) is not on the network list", raises?(LoadError) { require 'Socket' })
  io_wait = begin
    require 'io/wait'
    :resolved
  rescue LoadError
    :load_error
  end
  check_true("require 'io/wait' is not absorbed",
             io_wait == :load_error || !($LOADED_FEATURES - features_before).include?('io/wait.rb'))
  check('no socket classes defined (RC33)',
        [:TCPSocket, :UDPSocket, :BasicSocket].map { |name| Object.const_defined?(name) }, SOCKET_CLASSES_BEFORE)
  %w[dl dl/import Win32API fiddle win32/registry].each do |feature|
    result = begin
      require(feature)
    rescue LoadError => e
      e
    end
    check("Win32 shim require '#{feature}' still absorbed", result.is_a?(LoadError), false)
  end

  # TC17 / RC36-RC38
  oem = [
    [:OEM_1, 0xBA, :SEMICOLON, 51], [:OEM_PLUS, 0xBB, :EQUALS, 46],
    [:OEM_COMMA, 0xBC, :COMMA, 54], [:OEM_MINUS, 0xBD, :MINUS, 45],
    [:OEM_PERIOD, 0xBE, :PERIOD, 55], [:OEM_2, 0xBF, :SLASH, 56],
    [:OEM_3, 0xC0, :GRAVE, 53], [:OEM_4, 0xDB, :LEFTBRACKET, 47],
    [:OEM_5, 0xDC, :BACKSLASH, 49], [:OEM_6, 0xDD, :RIGHTBRACKET, 48],
    [:OEM_7, 0xDE, :APOSTROPHE, 52]
  ]
  map_vk = Win32API.new('user32.dll', 'MapVirtualKey', 'ii', 'i')
  oem.each do |name, vk, scan, value|
    check("WIN32[#{name}]", Scancodes::WIN32[name], vk)
    check("WIN2SDL[#{name}]", Scancodes::WIN2SDL[name], scan)
    check("SDL[#{scan}]", Scancodes::SDL[scan], value)
    check("MapVirtualKey(0x#{vk.to_s(16)}, 0)", map_vk.call(vk, 0), value)
  end
  check('MapVirtualKey(0xE2, 0) has no mapping', map_vk.call(0xE2, 0), 0)
  check('WIN2SDL default stays UNKNOWN', Scancodes::WIN2SDL[:NO_EXISTE], :UNKNOWN)
  check('WIN2SDL keeps BACK', Scancodes::WIN2SDL[:BACK], :BACKSPACE)
  check('WIN2SDL keeps CAPITAL', Scancodes::WIN2SDL[:CAPITAL], :CAPSLOCK)
  check('WIN2SDL keeps PRIOR/NEXT', [Scancodes::WIN2SDL[:PRIOR], Scancodes::WIN2SDL[:NEXT]], [:PAGEUP, :PAGEDOWN])
  check('WIN2SDL keeps numpad and modifiers',
        [Scancodes::WIN2SDL[:NUMPAD4], Scancodes::WIN2SDL[:LCONTROL], Scancodes::WIN2SDL[:RMENU]],
        [:KP_4, :LCTRL, :RALT])
  check('WIN32INV is the exact inverse of WIN32', Scancodes::WIN32INV, Scancodes::WIN32.invert)
  check('MapVirtualKey of a letter still works', map_vk.call(0x41, 0), Scancodes::SDL[:A])

  module RunnerRuby18TextInputCompat
    def self.text_input_active?
      true
    end
  end
  check('MapVirtualKey answers 0 while native text input is active', map_vk.call(0xBB, 0), 0)

when 'env-clean'
  load_preload('platform_compat.rb')
  temp = ENV['FGPLAY_EXPECT_TEMP']
  check('TEMP is the process temporary folder', ENV['TEMP'], temp)
  check('TMP is the process temporary folder', ENV['TMP'], temp)
  check_true('TEMP exists and is writable', File.directory?(temp) && File.writable?(temp))
  %w[APPDATA LOCALAPPDATA SystemRoot windir USERPROFILE ALLUSERSPROFILE HOMEPATH].each do |name|
    check("#{name} is the data directory", ENV[name], '/datos/UD')
  end
  %w[HOMEDRIVE PATH PATHEXT].each do |name|
    check("#{name} is empty", ENV[name], '')
  end
  check('OS', ENV['OS'], 'Windows_NT')
  check('PROCESSOR_ARCHITECTURE', ENV['PROCESSOR_ARCHITECTURE'], 'x86')
  check_true('NUMBER_OF_PROCESSORS is a positive decimal',
             ENV['NUMBER_OF_PROCESSORS'] =~ /\A[0-9]+\z/ && ENV['NUMBER_OF_PROCESSORS'].to_i > 0)
  check_true('PROCESSOR_LEVEL is decimal', ENV['PROCESSOR_LEVEL'] =~ /\A[0-9]+\z/)
  check_true('PROCESSOR_REVISION is four hex digits', ENV['PROCESSOR_REVISION'] =~ /\A[0-9a-fA-F]{4}\z/)
  identifier = ENV['PROCESSOR_IDENTIFIER'].to_s
  shape = identifier.match(/\A(\S+) Family (\d+) Model (\d+) Stepping (\d+), \S+\z/)
  check_true('PROCESSOR_IDENTIFIER has the Windows shape', shape)
  if shape
    check('PROCESSOR_LEVEL matches the family', ENV['PROCESSOR_LEVEL'], shape[2])
    check('PROCESSOR_REVISION packs model and stepping', ENV['PROCESSOR_REVISION'].downcase,
          format('%02x%02x', shape[3].to_i, shape[4].to_i))
  end
  %w[COMPUTERNAME USERDOMAIN SESSIONNAME USERNAME].each do |name|
    check_true("#{name} is non-empty", ENV[name].is_a?(String) && !ENV[name].empty?)
  end
  check_true('Platform not defined', !ENV.key?('Platform'))
  check_true('AV_APPDATA not defined', !ENV.key?('AV_APPDATA'))

when 'env-preexisting'
  load_preload('platform_compat.rb')
  check('existing TEMP kept', ENV['TEMP'], '/otra')
  check('existing empty USERNAME kept', ENV['USERNAME'], '')
  check('TMP still filled', ENV['TMP'], ENV['FGPLAY_EXPECT_TEMP'])
  check('APPDATA from System.data_directory', ENV['APPDATA'], USERDATA)

when 'env-no-data-dir'
  outcome = begin
    load_preload('platform_compat.rb')
    :loaded
  rescue StandardError => e
    e
  end
  check('platform_compat loads when data_directory fails', outcome, :loaded)
  fallback = File.join(ENV['FGPLAY_EXPECT_TEMP'].to_s, 'UserData')
  check('APPDATA falls back to <temp>/UserData', ENV['APPDATA'], fallback)
  check('LOCALAPPDATA falls back too', ENV['LOCALAPPDATA'], fallback)
  check_true('the fallback folder is not created', !File.exist?(fallback))

when 'plane-predefined'
  $VERBOSE = true
  recorder = StderrRecorder.new
  real_stderr = $stderr
  $stderr = recorder
  begin
    load_preload('platform_compat.rb')
  ensure
    $stderr = real_stderr
    $VERBOSE = false
  end
  check('a PlaneSpeedUp defined earlier is kept', Graphics::PlaneSpeedUp, true)
  check('no constant warning', section_warnings(recorder.text), [])

when 'game-require'
  # A game that brings its own `require` and Ruby's standard library in Ruby:
  # openssl.rb is there, the extension it needs is not. The game's `require`
  # answers false for what it cannot find, so openssl.rb goes on and fails.
  load_preload('platform_compat.rb')
  mkdir_p('stdlib')
  { 'openssl' => "require 'openssl.so'\nmodule HalfOpenSSL\n  alias missing_one not_defined\nend\n",
    'archive' => "require 'openssl'\nmodule Archive; end\n",
    'broken' => "module Broken\n  alias missing_one not_defined\nend\n" }.each do |name, source|
    File.open("stdlib/#{name}.rb", 'wb') { |io| io.write(source) }
  end
  $game_required = []
  module Kernel
    def require(name)
      $game_required << name
      path = "stdlib/#{name}.rb"
      return false unless File.file?(path)
      eval(File.open(path, 'rb') { |io| io.read }, TOPLEVEL_BINDING, path)
      true
    end
  end
  answer = begin
    require 'archive'
  rescue StandardError, LoadError => e
    e
  end
  check("a library that asks for openssl loads with the game's require", answer, true)
  check_true('and is complete', Object.const_defined?(:Archive))
  check("the game's require was asked", $game_required, ['archive', 'openssl', 'openssl.so'])
  check_true("a library of the game that fails still says so", raises?(NameError) { require 'broken' })

when 'game-constants'
  # A constant the game itself defines later is a NameError, as in any Ruby;
  # a Windows library that is not there is still answered with a stub.
  section = lambda { |name, source| [0, name, '', source] }
  $RGSS_SCRIPTS = [
    section.call('PSystem_System', "def early\n  LanguageSelection.new\nend\n"),
    section.call('RGSS Linker', "module SkippedLibrary\nend\n"),
    section.call('Selection', "class LanguageSelection < Object\nend\nWindow::Tail = 1\n" \
                              "FIRST = SECOND ||= 2\nif FmodThing == 1 || {OtherThing => 1}\nend\n" \
                              "# class CommentedOut\n=begin\nclass BlockedOut\nend\n=end\n" \
                              "Object.const_set(:SetLater, 1)\nclass GameError < ArgumentError; end\n\xF1"),
    nil, ['broken row']
  ]
  mkdir_p('Scripts/Extra')
  File.open('Scripts/Extra/a.rb', 'wb') { |io| io.write("module LooseModule\nend\n") }
  mkdir_p('Data')
  File.open('Data/PluginScripts.rxdata', 'wb') { |io| io.write('plugins') }
  require 'zlib'
  Kernel.module_eval do
    def load_data(_path, *_args)
      [['Plugin', {}, [['a.rb', Zlib::Deflate.deflate("class PluginClass\nend\n")]]]]
    end
  end
  load_preload('platform_compat.rb')

  [:LanguageSelection, :Tail, :FIRST, :SECOND, :SetLater, :GameError, :LooseModule, :PluginClass].each do |name|
    error = begin
      Object.const_get(name)
    rescue NameError => e
      e
    end
    check("#{name} is a NameError", error.class, NameError)
    check("#{name} is named in the error", error.is_a?(NameError) && error.name.to_s, name.to_s)
  end
  message = begin
    eval('Graphics::LanguageSelection', TOPLEVEL_BINDING, 'Section092', 92)
  rescue NameError => e
    [e.message[/\Auninitialized constant Graphics::LanguageSelection/], e.backtrace[0][/\ASection092:92/]]
  end
  check('the error names the place that asked', message,
        ['uninitialized constant Graphics::LanguageSelection', 'Section092:92'])
  [:FmodEx, :FmodThing, :OtherThing, :CommentedOut, :BlockedOut, :SkippedLibrary].each do |name|
    check("#{name} is still a stub", Object.const_get(name), IOS::NullStub)
  end
  check('an unknown error class can still be raised', LibraryLoadError.superclass, StandardError)
  # Once its turn comes the game defines it, whatever its superclass.
  eval("class GameError < ArgumentError; end", TOPLEVEL_BINDING)
  check('the game defines its own error class', GameError.superclass, ArgumentError)

else
  warn "unknown scenario #{SCENARIO}"
  exit 2
end

if $failures.zero?
  puts "PASS #{$checks} checks (#{SCENARIO}, Ruby #{RUBY_VERSION})"
else
  warn "#{$failures} of #{$checks} checks FAILED (#{SCENARIO}, Ruby #{RUBY_VERSION})"
  exit 1
end
