#!/usr/bin/env ruby
# -*- coding: utf-8 -*-
# Behaviour tests for scripts/postload/rgss_plugin_stubs.rb on a
# fake engine, in engine order:
#   platform_compat.rb (preload) -> ShellsGame scenario scripts (the "game")
#   -> rgss_plugin_stubs.rb (postload) -> ShellsGame main.rb (Main).
# The ShellsGame fixture (Tests/Fixtures/ShellsGame) carries the per-plugin
# checks so the same project can also run on the real engine; this harness
# adds what only a fake engine can observe: silence (RB2), no leaks into
# core classes or globals (RB4), idempotence (RB3/TB15), native text calls
# (RB12/TB7), no Save folder (TB8) and the screenshot fallback (TB14).
#
# Run: ruby tools/test_rgss_plugin_stubs.rb SCENARIO WIDTHxHEIGHT WORKDIR
# Scenarios: rgss3_full rgss3_wrapper rgss2_thumbnail rgss1_bare
# conflicting_shapes. Scripts/ios-engine/test-compat-scripts.py runs them all.
# Must itself stay Ruby 1.8.7-compatible and use no stdlib.

SCENARIO = ARGV[0] || 'rgss1_bare'
SCREEN = (ARGV[1] || '640x480').split('x').map { |part| part.to_i }
TOOLS_DIR = File.dirname(File.expand_path(__FILE__))
ENGINE = File.expand_path('..', TOOLS_DIR)
POSTLOAD = File.join(ENGINE, 'scripts', 'postload', 'rgss_plugin_stubs.rb')
PRELOAD = File.join(ENGINE, 'scripts', 'preload', 'platform_compat.rb')
FIXTURE = ENV['SHELLS_GAME_FIXTURE'] ||
          File.expand_path(File.join('..', '..', 'Tests', 'Fixtures', 'ShellsGame'), ENGINE)
WORK = File.expand_path(ARGV[2] || File.join(ENV['TMPDIR'] || '/tmp', "fgplay-shells-#{$$}"))
GAME = File.join(WORK, 'Game')
RGSS_VERSION = { 'rgss3_full' => 3, 'rgss3_wrapper' => 3, 'rgss2_thumbnail' => 2 }[SCENARIO] || 1

def mkdir_p(path)
  return if File.directory?(path)

  mkdir_p(File.dirname(path))
  Dir.mkdir(path)
end

mkdir_p(GAME)
mkdir_p(File.join(WORK, 'UserData'))
mkdir_p(File.join(WORK, 'State'))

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

class OutputRecorder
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
    parts = [''] if parts.empty?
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

def read_source(path)
  source = File.open(path, 'rb') { |io| io.read }
  source.force_encoding('UTF-8') if source.respond_to?(:force_encoding)
  source
end

# Like the engine, every script gets a fresh top-level scope: its locals are
# neither shared with this harness nor with the other scripts.
def run_script(path)
  eval(read_source(path), nil, path, 1)
end

# ---------------------------------------------------------------- fake engine
$fake_log = []
$fake_native_text = []
$fake_files = []
$fake_screenshots = []

class SDLError < Exception; end # engine errors do not derive from StandardError

module System
  def self.puts(*args)
    $fake_log.concat(args.map { |arg| arg.to_s })
  end

  def self.rpg_version
    RGSS_VERSION
  end

  def self.data_directory(*_args)
    File.join(WORK, 'UserData')
  end

  def self.managed_config_dir
    File.join(WORK, 'State')
  end

  def self.is_windows?
    false
  end
end

class Color
  attr_reader :red, :green, :blue, :alpha

  def initialize(red = 0, green = 0, blue = 0, alpha = 255)
    @red = red
    @green = green
    @blue = blue
    @alpha = alpha
  end
end

class Rect
  attr_accessor :x, :y, :width, :height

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
end

class Bitmap
  attr_reader :width, :height, :operations

  def initialize(width, height)
    @width = width
    @height = height
    @disposed = false
    @operations = []
  end

  def rect
    Rect.new(0, 0, @width, @height)
  end

  def fill_rect(*args)
    @operations << [:fill_rect, args.length]
  end

  def gradient_fill_rect(*args)
    @operations << [:gradient_fill_rect, args.length]
  end

  def draw_text(*args)
    $fake_native_text << [:draw_text, args[4] || args[1]]
    nil
  end

  def text_size(text)
    $fake_native_text << [:text_size, text]
    Rect.new(0, 0, text.to_s.length * 8, 16)
  end

  def to_file(path)
    raise SDLError, "cannot write #{path}" unless File.directory?(File.dirname(path))

    File.open(path, 'wb') { |io| io.write("bitmap #{@width}x#{@height}") }
    $fake_files << path
    nil
  end

  def dispose
    @disposed = true
  end

  def disposed?
    @disposed
  end
end

class Viewport
  def initialize(*_args)
    @disposed = false
  end

  def dispose
    @disposed = true
  end
end

class Sprite
  attr_reader :viewport

  def initialize(viewport = nil)
    @viewport = viewport
    @disposed = false
  end

  def dispose
    @disposed = true
  end

  def disposed?
    @disposed
  end
end

module Graphics
  @screenshot_fails = false

  class << self
    attr_accessor :screenshot_fails
  end

  def self.width
    SCREEN[0]
  end

  def self.height
    SCREEN[1]
  end

  def self.update; end

  def self.frame_count
    0
  end

  def self.screenshot(path)
    raise SDLError, 'screenshot failed' if @screenshot_fails

    $fake_screenshots << path
  end
end

module Input
  # No key is ever held in this harness; any button number is "not pressed".
  def self.press?(_button)
    false
  end

  def self.trigger?(_button)
    false
  end

  def self.repeat?(_button)
    false
  end
end

module Kernel
  def self.msgbox(*_args)
    :dialog
  end
end

unless Kernel.method_defined?(:load_data)
  Kernel.module_eval do
    def load_data(_path, *_args); end

    def save_data(_obj, _path, *_args); end
  end
end

ENV.delete('MKXPZ_CERTIFIED_RUNTIME_PROFILE')
$KCODE = 'UTF8' if RUBY_VERSION < '1.9'
Dir.chdir(GAME)

# ---------------------------------------------------------------- engine order
run_script(PRELOAD)
Object.const_set(:SHELLS_SCENARIO, SCENARIO)
run_script(File.join(FIXTURE, 'scenarios.rb'))

CORE_CLASSES = %w[Object Kernel BasicObject Module Class Comparable Enumerable String Symbol Array Hash
                   Numeric Integer Float NilClass TrueClass FalseClass Proc].select do |name|
  Object.const_defined?(name)
end.map { |name| Object.const_get(name) }

def core_surface
  CORE_CLASSES.map do |klass|
    [klass.name,
     klass.instance_methods(false).map { |name| name.to_s }.sort,
     klass.private_instance_methods(false).map { |name| name.to_s }.sort,
     klass.singleton_methods(false).map { |name| name.to_s }.sort]
  end
end

SHELL_NAMES = %w[Game Map_Saver TH Cache DataManager Wora_NSS TKTK_Bitmap KGC MessageEnhance ZiifSaveLayoutA
                 Window_ZiifSaveFile HN_Light Sprite_Dark InputMouse Game_Event YSE].freeze

# What the postload leaves behind, in a comparable form.
def shell_state
  state = []
  SHELL_NAMES.each do |name|
    next state << [name, :absent] unless Object.const_defined?(name)

    holder = Object.const_get(name)
    constants = holder.constants.map { |constant| constant.to_s }.sort.map do |constant|
      value = holder.const_get(constant)
      [constant, value.is_a?(Module) ? value.name : value.inspect]
    end
    methods = (holder.singleton_methods(false) + (holder.is_a?(Module) ? holder.instance_methods(false) : []))
    state << [name, holder.class.name, constants, methods.map { |method| method.to_s }.sort]
  end
  state << ['TH::Map_Saver', TH::Map_Saver.constants.map { |c| [c.to_s, TH::Map_Saver.const_get(c)] }.sort] if Object.const_defined?(:TH)
  state << ['YSE', YSE::PATCH_SYSTEM::LOAD_CONFIGURATION.inspect] if Object.const_defined?(:YSE)
  state << ['Bitmap', %w[_draw_text _text_size exportBitmap].map do |name|
    Bitmap.method_defined?(name) ? [name, Bitmap.instance_method(name).arity] : [name, :absent]
  end]
  state
end

def run_postload_quietly
  recorder = OutputRecorder.new
  saved = [$stdout, $stderr, $VERBOSE]
  $stdout = recorder
  $stderr = recorder
  $VERBOSE = true
  error = nil
  begin
    run_script(POSTLOAD)
  rescue Exception => e # rubocop:disable Lint/RescueException
    error = e
  ensure
    $stdout, $stderr, $VERBOSE = saved
  end
  [error, recorder.text]
end

# Match-group pseudo globals ($1, $~...) come and go with the harness's own
# regexps; only real variables count.
def real_globals
  global_variables.map { |name| name.to_s }.reject { |name| name =~ /\A\$(?:\d+|[~&`'+])\z/ }.sort
end

globals_before = real_globals
surface_before = core_surface
$fake_log = []

# ---------------------------------------------------------------- postload
error, output = run_postload_quietly
check('postload finishes without an exception (RB1)', error && "#{error.class}: #{error.message}", nil)
check('postload prints nothing and raises no warnings (RB2)', output, '')
expected_log = if SCENARIO == 'conflicting_shapes'
                 ['Map_Saver', 'Cache save previews', 'HN_Light']
               else
                 []
               end
check('one log line per skipped block, none otherwise',
      $fake_log.map { |line| line[/\A\[rgss_plugin_stubs\] (.+?) skipped:/, 1] }, expected_log)
check('no global variables added (RB4)', real_globals - globals_before, [])
check('no core-class methods added (RB4)', core_surface, surface_before)

# TB15: evaluating the postload again leaves the same state, silently.
state_once = shell_state
log_once = $fake_log.dup
error, output = run_postload_quietly
check('second evaluation finishes without an exception', error && "#{error.class}: #{error.message}", nil)
check('second evaluation is silent', output, '')
check('second evaluation keeps the same state (RB3)', shell_state, state_once)
check('second evaluation logs the same skips', $fake_log.length, log_once.length * 2)
if Bitmap.method_defined?(:_draw_text) && Bitmap.private_method_defined?(:fgplay_native_draw_text) &&
   SCENARIO != 'rgss3_full'
  check_true('_draw_text is the native method captured by platform_compat (RB12)',
             Bitmap.instance_method(:_draw_text) == Bitmap.instance_method(:fgplay_native_draw_text))
end

# ---------------------------------------------------------------- Main
$fake_native_text = []
main_output = OutputRecorder.new
saved_stdout = $stdout
$stdout = main_output
main_error = nil
begin
  run_script(File.join(FIXTURE, 'main.rb'))
rescue Exception => e # rubocop:disable Lint/RescueException
  main_error = e
ensure
  $stdout = saved_stdout
end
check('Main finishes', main_error && "#{main_error.class}: #{main_error.message}", nil)
main_output.text.split("\n").grep(/\ASHELLS_CHECK FAIL/).each do |line|
  check('ShellsGame check', line, nil)
end
result = main_output.text[/^SHELLS_RESULT .*$/]
check_true("ShellsGame reports a result (#{result})", result && result =~ /failures=0\z/ && result !~ /checks=0 /)

antilag = main_output.text[/^SHELLS_VALUE antilag=(.*)$/, 1]
expected_antilag = {
  ['rgss3_full', 640, 480] => '[0, 19, 14]',
  ['rgss3_full', 544, 416] => '[0, 16, 12]',
  ['rgss3_wrapper', 640, 480] => '[-2, 21, 16]'
}[[SCENARIO, SCREEN[0], SCREEN[1]]]
check("anti-lag range at #{SCREEN.join('x')} (RB15)", antilag, expected_antilag) if expected_antilag

# TB7: the wrapper's _draw_text reached the native renderer exactly once.
if SCENARIO == 'rgss3_wrapper'
  check('the wrapper reached native draw_text once',
        $fake_native_text.select { |call| call == [:draw_text, 'hola'] }.length, 1)
end

# TB8: no Save folder was created by the replaced make_thumbnail.
check_true('make_thumbnail created no Save folder', !File.exist?(File.join(GAME, 'Save')))

# B05: the bitmap's own pixels go to the requested file, not a screenshot.
exported = File.join(WORK, 'export.png')
$fake_screenshots = []
check('exportBitmap returns nil', Bitmap.new(8, 8).exportBitmap(exported, 0), nil)
check_true('exportBitmap wrote the requested file', File.file?(exported))
check('exportBitmap did not take a screenshot', $fake_screenshots, [])

# TB14: without Bitmap#to_file it falls back to Graphics.screenshot, and a
# failing screenshot still does not raise.
Bitmap.send(:alias_method, :fake_saved_to_file, :to_file)
Bitmap.send(:remove_method, :to_file)
check('fallback screenshot path', Bitmap.new(8, 8).exportBitmap('shot.png', 0), nil)
check('fallback wrote the requested path only', $fake_screenshots, ['shot.png'])
Graphics.screenshot_fails = true
outcome = begin
  Bitmap.new(8, 8).exportBitmap('tmp.png', 0)
rescue Exception => e # rubocop:disable Lint/RescueException
  e
end
check('exportBitmap with a failing screenshot', outcome, nil)
Bitmap.send(:alias_method, :to_file, :fake_saved_to_file)

if $failures.zero?
  puts "PASS #{$checks} checks (#{SCENARIO} #{SCREEN.join('x')}, #{result}, Ruby #{RUBY_VERSION})"
else
  warn "#{$failures} of #{$checks} checks FAILED (#{SCENARIO}, Ruby #{RUBY_VERSION})"
  warn main_output.text
  exit 1
end
