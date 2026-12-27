# Run with --disable-gems: exercise captured RubyGems against our resource config.
resource = File.realpath(ARGV.shift)
stdlib = File.realpath(ARGV.shift)
case_name = ARGV.shift
raise 'RbConfig preloaded before fixture' if defined?(RbConfig)
# Keep host extension paths for this CLI fixture, never Windows config paths.
$LOAD_PATH.unshift(stdlib)
$LOAD_PATH.unshift(resource)
module Kernel
  [:system, :exec, :spawn, :fork, :`].each do |method|
    define_method(method) { |*args| raise 'Subprocess attempted: ' + method.to_s }
  end
end
class << IO
  def popen(*args); raise 'IO.popen attempted'; end
end
$checks = 0
def check(value, message)
  $checks += 1
  raise message unless value
end
require 'rbconfig'
check($LOADED_FEATURES.any? { |f| f == File.join(resource, 'rbconfig.rb') }, 'wrong rbconfig loaded')
check(!$LOADED_FEATURES.any? { |f| f.include?('x64-mingw32/rbconfig') }, 'Windows config loaded')
root = File.expand_path('../..', resource)
case case_name
when 'relocation'
  check(RbConfig::TOPDIR == root, 'TOPDIR not relocated')
  check(RbConfig::CONFIG['prefix'] == root, 'prefix not relocated')
  check(RbConfig::CONFIG['rubylibdir'] == resource, 'rubylibdir not relocated')
  check(RbConfig::CONFIG['topdir'] == resource, 'topdir not relocated')
  ['bindir','libdir','includedir','rubyarchdir','sitelibdir','vendorlibdir'].each do |name|
    check(RbConfig::CONFIG[name].index(root + '/') == 0, name + ' outside resource root')
  end
when 'truth'
  check([RbConfig::CONFIG['MAJOR'], RbConfig::CONFIG['MINOR'], RbConfig::CONFIG['TEENY']] == ['3','1','3'], 'wrong MRI version')
  check(RbConfig::CONFIG['arch'] == 'arm64-darwin', 'wrong architecture')
  check(RbConfig::CONFIG['SDKROOT'] == '', 'host SDK probing remained')
  check(RbConfig::CONFIG['DLEXT'] != 'dll', 'Windows extension format advertised')
when 'expansion'
  check(RbConfig.expand('$(prefix)/probe'.dup) == root + '/probe', 'expansion failed')
  check(RbConfig::MAKEFILE_CONFIG['bindir'].include?('$(exec_prefix)'), 'raw makefile references lost')
  check(RbConfig.ruby.index(root + '/') == 0, 'Ruby command path not relocated')
when 'rubygems'
  require 'rubygems'
  check($LOADED_FEATURES.include?(File.join(stdlib, 'rubygems.rb')), 'wrong RubyGems loaded')
  check(Gem::Version.new('19.5.0') > Gem::Version.new('19.4.0'), 'version comparison failed')
  check(Gem::Version.correct?('19.5.0'), 'version validator failed')
  check(!Gem.win_platform?, 'RubyGems thinks Windows')
when 'timeout'
  require 'timeout'
  check(Timeout.timeout(2) { 42 } == 42, 'Timeout unusable')
  check($LOADED_FEATURES.include?(File.join(stdlib, 'timeout.rb')), 'wrong Timeout loaded')
else
  raise 'Unknown case'
end
puts 'PASS ' + case_name + ' assertions=' + $checks.to_s + ' ruby=' + RUBY_VERSION
