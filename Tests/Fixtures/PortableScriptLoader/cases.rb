# Synthetic loader contract: never evaluate captured game scripts.
ADAPTER = File.expand_path(ARGV.shift)
CASE = ARGV.shift
module System
  def self.platform; 'iOS'; end
  def self.puts(value); ($messages ||= []) << value; end
end
module MKXP
  def self.apply_overrides(value); value; end
end
module Graphics
  def self.update; end
end
module Input
  def self.update; end
end
module Audio
  def self.se_play; end
end
load ADAPTER
$assertions = 0
def check(value, message)
  $assertions += 1
  raise message unless value
end
def expect_failure(fragment)
  begin
    yield
  rescue StandardError => error
    check(error.message.include?(fragment), 'wrong rejection: ' + error.message)
    return
  end
  raise 'Expected rejection: ' + fragment
end
LOADER = <<'SOURCE'
def gem(name)
  if $joiplay
    require File.expand_path("../gems/" + name + ".rb", __FILE__)
  else
    require name
  end
end
if $joiplay
  if !File.exist?("Game.exe") || File.size("Game.exe") > 0
    print "Please download the JoiPlay version of the game instead of the Windows version."
    exit
  end
  plugin = MKXP.plugin_version.to_i rescue 0
  if plugin < 12053
    exit
  end
end
SCRIPTS.each do |path|
  code = File.open('Scripts/' + path + '.rb', 'r') { |f| f.read }
  code = MKXP.apply_overrides(code) if $joiplay
  eval(code, nil, path)
end

# Prevents game from forcibly closing after an error so you can restart using F12.
loop do
  Graphics.update
  Input.update
end
SOURCE
# What a game's own update leaves: the same question about Game.exe, with every
# other part of the loader written another way.
UPDATED = <<'SOURCE'
if $joiplay
  if !File.exist?("Game.exe") || File.size("Game.exe") > 0
    raise "Please download the JoiPlay version of the game instead of the Windows version."
  end
  plugin = MKXP.plugin_version.to_i rescue 0
  if PASSWORD != '' && plugin < 12100
    exit
  elsif plugin < 12053
    exit
  end
end
def loadScript(file)
  code = File.open(file, 'r') { |f| f.read }
  eval(code, nil, file)
end
SCRIPTS.each do |path|
  next if path.nil?
  loadScript('Scripts/' + path + '.rb')
end
begin
  loop do
    Graphics.update
    Input.update
  end
rescue Reset => e
  raise e
end
SOURCE
Dir.mkdir('Scripts')
File.open('Scripts/ScriptLoader.rb', 'wb') { |f| f.write(LOADER) }
File.open('Scripts/Module.rb', 'wb') { |f| f.write('module Synthetic; end') }
path = 'Scripts/ScriptLoader.rb'
original = File.open(path, 'rb') { |f| f.read }
case CASE
when 'transform'
  adapted = File.read(path)
  check(adapted.include?('!RPGMRPortableScriptLoader.admit!(SCRIPTS)'), 'gate was not transformed')
  check(adapted.lines.to_a.size == original.lines.to_a.size, 'line count changed')
  restored = adapted.sub('!RPGMRPortableScriptLoader.admit!(SCRIPTS)', '!File.exist?("Game.exe") || File.size("Game.exe") > 0')
  restored = restored.sub('if $joiplay && File.file?(File.expand_path("../gems/" + name + ".rb", __FILE__))', 'if $joiplay')
  restored = restored.sub("Input.update; raise Reset if Input.trigger?(Input::C)", 'Input.update')
  check(restored == original, 'changed more than the declared places')
when 'restart', 'no-restart'
  # After an error the game waits for F12, a key phones do not have.
  class Reset < Exception; end
  module Input
    C = 13
    def self.trigger?(button); button == C && $frames == 3; end
  end
  def Graphics.update
    $frames = ($frames || 0) + 1
    raise StopIteration, 'still waiting' if $frames == 10
  end
  text = original
  text = original.sub("  Input.update\nend", "  Input.update\n  Mouse.update\nend") if CASE == 'no-restart'
  ending = RPGMRPortableScriptLoader.adapt(path, text)
  ending = ending[ending.index("loop do\n  Graphics.update")..-1]
  if CASE == 'no-restart'
    check(ending.include?("Input.update\n  Mouse.update"), 'an unknown ending was changed')
  else
    begin
      eval(ending)
      check(false, 'OK does nothing')
    rescue Reset
      check($frames == 3, 'restarted without a button')
    end
  end
when 'updated'
  adapted = RPGMRPortableScriptLoader.adapt(path, UPDATED)
  check(adapted.include?('if !RPGMRPortableScriptLoader.admit!(SCRIPTS)'), 'an updated game would not start')
  check(adapted.include?("\n    Input.update; raise Reset if Input.trigger?(Input::C)\n"), 'OK does nothing after an error')
  check(adapted.lines.to_a.size == UPDATED.lines.to_a.size, 'line count changed')
when 'opened'
  expected = File.read(path)
  check(expected != original, 'loader was not adapted')
  check(File.open(path) { |f| f.read } == expected, 'a loader read through File.open was not adapted')
  check(File.open(path, 'r') { |f| f.read } == expected, "mode 'r' was not adapted")
  file = File.open(path)
  check(file.read == expected, 'a loader opened without a block was not adapted')
  file.close
  check(File.open(path) { |f| f.read(27) } == original[0, 27], 'partial read changed')
  check(File.open(path) { |f| f.gets } == original.lines.to_a[0], 'reading by lines changed')
  check(File.open('Scripts/Module.rb') { |f| f.read } == 'module Synthetic; end', 'another file changed')
  File.open(path, 'a') { |f| f.write('#') }
  check(File.size(path) == original.size + 1, 'writing changed')
when 'partial'
  check(File.read(path, 27) == original[0, 27], 'partial read changed')
  check(File.read(path, nil, 0) == original, 'explicit full-length read unexpectedly changed')
when 'other-path'
  File.open('Scripts/Other.rb', 'wb') { |f| f.write(original) }
  check(File.read('Scripts/Other.rb') == original, 'other filename transformed')
  Dir.mkdir('Other'); File.open('Other/ScriptLoader.rb', 'wb') { |f| f.write(original) }
  check(File.read('Other/ScriptLoader.rb') == original, 'other directory transformed')
when 'unknown'
  unknown = "print 'ordinary script'\n"
  File.open(path, 'wb') { |f| f.write(unknown) }
  check(File.read(path) == unknown, 'unknown loader transformed')
when 'unknown-gem-function'
  unknown = original.sub('def gem(name)', 'def custom_gem(name)')
  adapted = RPGMRPortableScriptLoader.adapt(path, unknown)
  check(adapted.include?("def custom_gem(name)\n  if $joiplay\n"), 'unknown gem helper transformed')
  check(adapted.include?('admit!(SCRIPTS)'), 'the gate does not depend on the gem helper')
when 'gem-fallback', 'gem-precedence', 'gem-missing'
  Dir.mkdir('stdlib'); Dir.mkdir('gems')
  $LOAD_PATH.unshift(File.expand_path('stdlib'))
  $joiplay = true
  adapted = File.read(path)
  # Evaluate only our synthetic helper, never the loader/script loop.
  helper = adapted[0, adapted.index("\nif $joiplay\n")]
  eval(helper)
  if CASE == 'gem-missing'
    begin
      gem('rpgmr_missing_dependency_88442')
      raise 'missing require became success'
    rescue LoadError
      check(true, 'real LoadError preserved')
    end
  else
    File.open('stdlib/synthetic_dependency.rb', 'wb') { |f| f.write('$dependency_source = :stdlib') }
    if CASE == 'gem-precedence'
      File.open('gems/synthetic_dependency.rb', 'wb') { |f| f.write('$dependency_source = :bundled') }
    end
    gem('synthetic_dependency')
    check($dependency_source == (CASE == 'gem-precedence' ? :bundled : :stdlib), 'wrong library precedence')
  end
when 'duplicate-gate'
  duplicate = original + "\n!File.exist?(\"Game.exe\") || File.size(\"Game.exe\") > 0\n"
  check(RPGMRPortableScriptLoader.adapt(path, duplicate) == duplicate, 'ambiguous gates changed')
when 'incomplete-shape'
  # Without the script list there is nothing to validate; without the message
  # the question about Game.exe is some other one.
  [['SCRIPTS.each do |path|', 'FILES.each do |path|'], ['JoiPlay version', 'other version']].each do |known, other|
    incomplete = original.sub(known, other)
    check(incomplete != original && RPGMRPortableScriptLoader.adapt(path, incomplete) == incomplete, 'unknown loader changed')
  end
when 'oversized'
  huge = original + '#' * 65537
  check(RPGMRPortableScriptLoader.adapt(path, huge) == huge, 'oversized loader changed')
when 'non-ios'
  def System.platform; 'Windows'; end
  check(File.read(path) == original, 'desktop loader changed')
when 'reload'
  original_reader = File.method(:rpgmr_read_without_portable_loader)
  load ADAPTER
  check(File.method(:rpgmr_read_without_portable_loader) == original_reader, 'reload changed underlying reader')
  check(File.read(path).scan('admit!').size == 1, 'reload nested adaptations')
when 'original'
  File.read(path)
  check(File.open(path, 'rb') { |f| f.read } == original, 'original bytes changed')
  check(File.size(path) == original.size, 'File.size changed')
  check(File.exist?(path), 'File.exist changed')
when 'admit'
  check(RPGMRPortableScriptLoader.admit!(['Module', nil]), 'valid module rejected')
  check($messages.size == 1 && $messages[0].include?('validated 1 Ruby modules'), 'missing admission diagnostic')
when 'missing-api'
  class << MKXP; remove_method :apply_overrides; end
  expect_failure('contrato') { RPGMRPortableScriptLoader.admit!(['Module']) }
  check(!$messages || $messages.empty?, 'successful diagnostic on rejection')
when 'missing-module'
  expect_failure('incompleto') { RPGMRPortableScriptLoader.admit!(['NotPresent']) }
when 'empty-module'
  File.open('Scripts/Empty.rb', 'wb') { |f| f.write('') }
  expect_failure('incompleto') { RPGMRPortableScriptLoader.admit!(['Empty']) }
when 'traversal'
  ['../Outside', './Module', '/Module', 'sub//Module', "bad\x00name", '..\\Outside'].each do |entry|
    expect_failure('ruta') { RPGMRPortableScriptLoader.admit!([entry]) }
  end
when 'symlink-escape'
  File.open('Outside.rb', 'wb') { |f| f.write('module Outside; end') }
  File.symlink('../Outside.rb', 'Scripts/Escaped.rb')
  expect_failure('incompleto') { RPGMRPortableScriptLoader.admit!(['Escaped']) }
when 'invalid-list'
  [nil, [], [nil], 'Module', [3]].each do |entries|
    expect_failure('') { RPGMRPortableScriptLoader.admit!(entries) }
  end
when 'legacy-no-admit'
  expect_failure('Ruby 3.1') { RPGMRPortableScriptLoader.admit!(['Module']) }
else
  raise 'Unknown case ' + CASE
end
puts 'PASS ' + CASE + ' ruby=' + RUBY_VERSION + ' assertions=' + $assertions.to_s
