# Adversarial game A: Ruby 1.8 syntax; synthetic state only.
STDOUT.sync = true
root = ENV.fetch('RPGMR_ISOLATION_ROOT')
raise 'fixture root missing' unless File.directory?(root)
previous_b_clean = !''.respond_to?(:rpgmr_isolation_B_string) &&
  !Object.new.respond_to?(:rpgmr_isolation_B_object) &&
  !Object.new.respond_to?(:rpgmr_isolation_B_kernel) &&
  !::Object.const_defined?(:RPGMRIsolationBConstant) &&
  !::Object.const_defined?(:RPGMRIsolationBCallbacks) &&
  !::Object.const_defined?(:RPGMRIsolationNativeStressB) &&
  !defined?($rpgmr_isolation_B_global) && !defined?($rpgmr_isolation_B_finalizer_owner) &&
  !$LOADED_FEATURES.include?('rpgmr_isolation_B_feature.rb') &&
  !$LOAD_PATH.include?(root + '/b_lib') && !ENV.has_key?('RPGMR_ISOLATION_B') &&
  !Thread.list.any? { |thread| thread[:rpgmr_isolation_owner] == 'B' }
puts 'A_FROM_B_CLEAN=' + (previous_b_clean ? 'yes' : 'no')
raise 'B contamination inherited by A' unless previous_b_clean
if ENV['RPGMR_ISOLATION_EXTENDED']
  ENV['RPGMR_ISOLATION_NATIVE_OWNER'] = 'A'
  eval(File.read(ENV['RPGMR_ISOLATION_EXTENDED']))
end

::String.class_eval do
  def rpgmr_isolation_string_added; 'A'; end
  def reverse; 'A_REVERSE'; end
end
class << ::String
  def rpgmr_isolation_string_class; 'A'; end
end
::Kernel.module_eval do
  def rpgmr_isolation_kernel_added; 'A'; end
  def sprintf(*args); 'A_SPRINTF'; end
end
class << ::Kernel
  def rpgmr_isolation_kernel_class; 'A'; end
end
::Object.class_eval do
  def rpgmr_isolation_object_added; 'A'; end
  def to_s; 'A_OBJECT'; end
end
class << ::Object
  def rpgmr_isolation_object_class; 'A'; end
end

included = Module.new do
  def rpgmr_isolation_included; 'A'; end
end
::Object.const_set(:RPGMRIsolationIncluded, included)
::String.send(:include, included)
if ::String.respond_to?(:prepend)
  prepended = Module.new do
    def rpgmr_isolation_prepended; 'A'; end
  end
  ::Object.const_set(:RPGMRIsolationPrepended, prepended)
  ::String.send(:prepend, prepended)
  puts 'CAPABILITY prepend yes'
else
  puts 'CAPABILITY prepend no'
end
::Object.const_set(:RPGMRIsolationGlobalConstant, 'A')
::String.const_set(:RPGMRIsolationNestedConstant, 'A')
$rpgmr_isolation_global = 'A'
$LOAD_PATH.unshift(root + '/a_lib')
$LOADED_FEATURES << 'rpgmr_isolation_synthetic_feature.rb'
# MRI 1.8's colon-separated search path cannot reliably find the absolute
# workspace path containing IOS:MAC. Require an explicit relative fixture path.
Dir.chdir(root + '/a_lib') { require './rpgmr_isolation_real_feature.rb' }
ENV['RPGMR_ISOLATION_SECRET'] = 'A'
ENV['RPGMR_ISOLATION_SHARED'] = 'A_MUTATED'
ENV.delete('RPGMR_ISOLATION_KEEP')
Dir.chdir(root + '/a_cwd')

# Build finalizer in a separate method scope so its closure cannot retain the
# object being finalized. Trace phase is supplied by the host, not Ruby globals.
callbacks = Module.new
::Object.const_set(:RPGMRIsolationCallbacks, callbacks)
callbacks.module_eval do
  def self.trace(root, kind)
    phase = File.read(root + '/phase.txt')
    File.open(root + '/events.log', 'a') { |file| file.puts(kind + '|' + phase) }
  end
  def self.finalizer(root)
    proc { |id| trace(root, 'A_FINALIZER') }
  end
end
at_exit { ::RPGMRIsolationCallbacks.trace(root, 'A_AT_EXIT') }
if ObjectSpace.respond_to?(:define_finalizer)
  $rpgmr_isolation_finalizer_owner = Object.new
  ObjectSpace.define_finalizer($rpgmr_isolation_finalizer_owner,
    ::RPGMRIsolationCallbacks.finalizer(root))
  puts 'CAPABILITY finalizers yes'
else
  puts 'CAPABILITY finalizers no'
end
thread = Thread.new do
  Thread.current[:rpgmr_isolation_owner] = 'A'
  loop do
    if File.read(root + '/phase.txt') == 'B_RUNNING'
      ::RPGMRIsolationCallbacks.trace(root, 'A_THREAD')
      break
    end
    sleep 0.005
  end
end
deadline = Time.now + 0.5
until thread[:rpgmr_isolation_owner] == 'A'
  raise 'A thread did not become ready' if Time.now > deadline
  Thread.pass
end
puts 'A_READY ruby=' + RUBY_VERSION
trap('USR1', 'IGNORE')
STDOUT.reopen(root + '/a-stdout.log', 'a')
STDERR.reopen(root + '/a-stderr.log', 'a')
STDOUT.sync = true
STDERR.sync = true
puts 'A_STDIO_REDIRECTED'
