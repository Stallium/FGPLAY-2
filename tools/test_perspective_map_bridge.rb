# frozen_string_literal: true
#
# Behaviour test of scripts/postload/perspective_map_bridge.rb (acceptance
# case TC-14) against a simulated engine: an
# HM7::Native module that records its calls and an MKXP.puts that records
# log lines. Each scenario runs in a child process so that globals and
# constants do not leak between them.
#
# Runs on the engine's Ruby versions and on the host Ruby:
#   ruby tools/test_perspective_map_bridge.rb
#   <Ruby 1.8.7>  tools/test_perspective_map_bridge.rb

ROOT = File.expand_path('..', File.dirname(__FILE__))
POSTLOAD = File.join(ROOT, 'scripts', 'postload', 'perspective_map_bridge.rb')
BOOTSTRAP = File.join(ROOT, 'binding', 'script-bootstrap.cpp')

HELPERS = %w(compute_m7 draw_heightmap draw_textureset apply_lighting
             draw_map_tileset refresh_map_tileset render_hm7 apply_opacity
             apply_zoom)

# A game script of the early kind: eight DLL handles and helpers, no zoom.
EARLY_GAME = <<-RUBY
  module HM7
    Compute_M7 = :dll_compute_m7
    Draw_Heightmap = :dll_draw_heightmap
    Draw_Textureset = :dll_draw_textureset
    Apply_Lighting = :dll_apply_lighting
    Draw_Map_Tileset = :dll_draw_map_tileset
    Refresh_Map_Tileset = :dll_refresh_map_tileset
    Render_HM7 = :dll_render_hm7
    Apply_Opacity = :dll_apply_opacity
    def self.compute_m7(*a); :game; end
    def self.draw_heightmap(*a); :game; end
    def self.draw_textureset(*a); :game; end
    def self.apply_lighting(*a); :game; end
    def self.draw_map_tileset(*a); :game; end
    def self.refresh_map_tileset(*a); :game; end
    def self.render_hm7(*a); :game; end
    def self.apply_opacity(*a); :game; end
  end
RUBY

# A later game script: the same plus Apply_Zoom / apply_zoom.
LATER_GAME = EARLY_GAME + <<-RUBY
  module HM7
    Apply_Zoom = :dll_apply_zoom
    def self.apply_zoom(*a); :game; end
  end
RUBY

# Only the minimal contract the spec names (two handles).
MINIMAL_GAME = <<-RUBY
  module HM7
    Draw_Map_Tileset = :dll_draw_map_tileset
    Render_HM7 = :dll_render_hm7
  end
RUBY

$failures = 0

def check(condition, message)
  raise message unless condition
end

def scenario(name)
  pid = fork do
    begin
      yield
      exit!(0)
    rescue Exception => error
      $stderr.puts "  #{error.class}: #{error.message}"
      (error.backtrace || [])[0, 3].each { |line| $stderr.puts "    #{line}" }
      exit!(1)
    end
  end
  Process.wait(pid)
  passed = $?.success?
  puts "#{passed ? 'PASS' : 'FAIL'} #{name}"
  $failures += 1 unless passed
end

# What the engine defines before any game script runs.
def simulate_engine(with_native = true)
  $bridge_log = []
  mkxp = Module.new
  (class << mkxp; self; end).send(:define_method, :puts) { |line| $bridge_log << line }
  Object.const_set(:MKXP, mkxp)

  hm7 = Module.new
  Object.const_set(:HM7, hm7)
  return unless with_native
  native = Module.new
  hm7.const_set(:Native, native)
  native.const_set(:AVAILABLE, true)
  calls = []
  native.const_set(:CALLS, calls)
  HELPERS.each do |helper|
    (class << native; self; end).send(:define_method, helper) do |*arguments|
      calls << [helper, arguments]
      "native #{helper}"
    end
  end
end

def run_game(source)
  eval(source, TOPLEVEL_BINDING)
end

def load_bridge
  load POSTLOAD
end

def singleton_names(mod)
  mod.singleton_methods.map { |name| name.to_s }.sort
end

def expect_installed(mode)
  check(singleton_names(HM7) == HELPERS.sort, "helpers: #{singleton_names(HM7).inspect}")
  HELPERS.each_with_index do |helper, index|
    result = HM7.__send__(helper, index, :argument)
    check(result == "native #{helper}", "#{helper} returned #{result.inspect}")
    check(HM7::Native::CALLS.last == [helper, [index, :argument]],
          "#{helper} forwarded #{HM7::Native::CALLS.last.inspect}")
  end
  check($mkxp_hm7_native == true, '$mkxp_hm7_native must be true')
  check(HM7::Native::WALL_LAYER_MODE == mode,
        "wall layer mode #{HM7::Native::WALL_LAYER_MODE.inspect}, want #{mode.inspect}")
  check($bridge_log.size == 1, "log lines: #{$bridge_log.inspect}")
  check($bridge_log.first.index('[hm7-shim]') == 0, "log line: #{$bridge_log.first.inspect}")
end

['generic_xp_ruby18_v1', 'generic_essentials_ruby18_v1', nil].each do |profile|
  scenario("no contract, profile #{profile.inspect}: silent and inert") do
    if profile
      ENV['MKXPZ_CERTIFIED_RUNTIME_PROFILE'] = profile
    else
      ENV.delete('MKXPZ_CERTIFIED_RUNTIME_PROFILE')
    end
    simulate_engine
    before = Object.constants.map { |name| name.to_s }.sort
    load_bridge
    check($bridge_log.empty?, "log lines: #{$bridge_log.inspect}")
    check(singleton_names(HM7).empty?, "new HM7 methods: #{singleton_names(HM7).inspect}")
    check(!defined?($mkxp_hm7_native), '$mkxp_hm7_native must stay undefined')
    check(!HM7::Native.constants.map { |name| name.to_s }.include?('WALL_LAYER_MODE'),
          'WALL_LAYER_MODE must not be set')
    check(Object.constants.map { |name| name.to_s }.sort == before, 'no new top-level constant')
  end
end

scenario('two handles only, generic_xp profile: all nine helpers redirected') do
  ENV['MKXPZ_CERTIFIED_RUNTIME_PROFILE'] = 'generic_xp_ruby18_v1'
  simulate_engine
  run_game(MINIMAL_GAME)
  load_bridge
  expect_installed(:top_cumulative)
end

scenario('early script without apply_zoom: top_cumulative, apply_zoom added') do
  ENV.delete('MKXPZ_CERTIFIED_RUNTIME_PROFILE')
  simulate_engine
  run_game(EARLY_GAME)
  load_bridge
  expect_installed(:top_cumulative)
  check($bridge_log.first.include?('Render_HM7'), 'log names the signal')
end

scenario('later script with apply_zoom: bottom_cumulative, zoom forwarded') do
  ENV['MKXPZ_CERTIFIED_RUNTIME_PROFILE'] = 'generic_essentials_ruby30_v1'
  simulate_engine
  run_game(LATER_GAME)
  load_bridge
  expect_installed(:bottom_cumulative)
  check(HM7.apply_zoom(:dst, :src, true) == HM7::Native.apply_zoom(:dst, :src, true),
        'HM7.apply_zoom must equal HM7::Native.apply_zoom')
  check(HM7::Native::CALLS[-2] == ['apply_zoom', [:dst, :src, true]], 'zoom arguments pass through')
end

scenario('a mode the game already set is kept') do
  simulate_engine
  run_game(LATER_GAME)
  HM7::Native.const_set(:WALL_LAYER_MODE, :reference)
  load_bridge
  check(HM7::Native::WALL_LAYER_MODE == :reference, 'game value overwritten')
  check($bridge_log.size == 1 && $bridge_log.first.include?('set by the game'), $bridge_log.inspect)
  check(HM7.render_hm7(1, 2, 3) == 'native render_hm7', 'still redirected')
end

scenario('helper methods without handle constants also count as the contract') do
  simulate_engine
  run_game("module HM7; def self.render_hm7(*a); :game; end; end")
  load_bridge
  expect_installed(:top_cumulative)
end

scenario('the optional layer count passes through') do
  simulate_engine
  run_game(LATER_GAME)
  load_bridge
  HM7.render_hm7(:params, :vars, :surfaces, 5)
  check(HM7::Native::CALLS.last == ['render_hm7', [:params, :vars, :surfaces, 5]], 'four arguments')
  HM7.draw_map_tileset(1, 2, 3, 4, 5, 6)
  check(HM7::Native::CALLS.last == ['draw_map_tileset', [1, 2, 3, 4, 5, 6]], 'six arguments')
end

scenario('an engine without HM7::Native leaves the game alone') do
  simulate_engine(false)
  run_game(EARLY_GAME)
  load_bridge
  check($bridge_log.empty?, 'no log line')
  check(HM7.render_hm7 == :game, 'game helper untouched')
  check(!defined?($mkxp_hm7_native), 'flag untouched')
end

scenario('a top-level constant named like a handle is not the contract') do
  simulate_engine
  Object.const_set(:Render_HM7, :unrelated)
  load_bridge
  check($bridge_log.empty? && singleton_names(HM7).empty?, 'must stay inert')
end

# Wiring: the bridge loads in every RGSS1 profile, generic_xp_* included,
# and after the other engine postloads.
scenario('bootstrap loads the bridge in the generic XP tier and in the full list') do
  source = File.read(BOOTSTRAP)
  body = source[source.index('void loadEnginePostloadsBeforeMain()')..-1]
  generic = body[body.index('if (isGenericCoreProfile(profile))')...body.index('const char *enginePostloads[]')]
  check(generic.include?('runBundledScript("Postload", "perspective_map_bridge", "POSTLOAD");'),
        'generic XP tier does not load the bridge')
  list = body[body.index('const char *enginePostloads[]')...body.index('nullptr')]
  names = list.scan(/"([a-z_0-9]+)"/).flatten
  check(names.last == 'perspective_map_bridge', "full list ends with #{names.last.inspect}")
end

if $failures.zero?
  puts "OK: perspective map bridge (Ruby #{RUBY_VERSION})"
else
  abort "FAILED: #{$failures} scenario(s) (Ruby #{RUBY_VERSION})"
end
