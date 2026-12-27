# Independent game B: knows the clean contract, never restores A mutations.
STDOUT.sync = true
root = ENV.fetch('RPGMR_ISOLATION_ROOT')
checks = []
check = proc do |name, clean|
  checks << [name, clean]
  puts 'CHECK ' + name + ' ' + (clean ? 'PASS' : 'LEAK')
end
check.call('String.added_instance', !''.respond_to?(:rpgmr_isolation_string_added))
check.call('String.replaced_instance', 'abc'.reverse == 'cba')
check.call('String.added_class', !::String.respond_to?(:rpgmr_isolation_string_class))
kernel_methods = (::Kernel.instance_methods + ::Kernel.private_instance_methods).map { |m| m.to_s }
check.call('Kernel.added_instance', !kernel_methods.include?('rpgmr_isolation_kernel_added'))
check.call('Kernel.replaced_instance', sprintf('%s', 'B') == 'B')
check.call('Kernel.added_class', !::Kernel.respond_to?(:rpgmr_isolation_kernel_class))
check.call('Object.added_instance', !Object.new.respond_to?(:rpgmr_isolation_object_added))
check.call('Object.replaced_instance', Object.new.to_s != 'A_OBJECT')
check.call('Object.added_class', !::Object.respond_to?(:rpgmr_isolation_object_class))
check.call('String.include', !''.respond_to?(:rpgmr_isolation_included))
if ::String.respond_to?(:prepend)
  check.call('String.prepend', !''.respond_to?(:rpgmr_isolation_prepended))
else
  puts 'SKIP String.prepend unsupported Ruby=' + RUBY_VERSION
end
check.call('Object.constant', !::Object.const_defined?(:RPGMRIsolationGlobalConstant))
check.call('String.constant', !::String.const_defined?(:RPGMRIsolationNestedConstant))
check.call('Object.include_module', !::Object.const_defined?(:RPGMRIsolationIncluded))
check.call('Object.callback_module', !::Object.const_defined?(:RPGMRIsolationCallbacks))
if ENV['RPGMR_ISOLATION_EXTENDED']
  check.call('native.extension_owner', !::Object.const_defined?(:RPGMRIsolationNativeStressA))
end
check.call('Object.feature_constant', !::Object.const_defined?(:RPGMRIsolationRealFeature))
check.call('global', !defined?($rpgmr_isolation_global))
check.call('finalizer_owner_global', !defined?($rpgmr_isolation_finalizer_owner))
check.call('load_path', !$LOAD_PATH.include?(root + '/a_lib'))
check.call('loaded_features.synthetic', !$LOADED_FEATURES.include?('rpgmr_isolation_synthetic_feature.rb'))
check.call('loaded_features.required', !$LOADED_FEATURES.any? { |feature| feature.include?('rpgmr_isolation_real_feature') })
check.call('ENV.added', !ENV.has_key?('RPGMR_ISOLATION_SECRET'))
check.call('ENV.replaced', ENV['RPGMR_ISOLATION_SHARED'] == 'BASELINE')
check.call('ENV.deleted', ENV['RPGMR_ISOLATION_KEEP'] == 'KEEP')
check.call('cwd', Dir.pwd == root + '/baseline')
previous_signal = trap('USR1', 'IGNORE')
check.call('signal.USR1', previous_signal == 'DEFAULT')
check.call('stdio.stdout', STDOUT.stat.dev.to_s == ENV['RPGMR_ISOLATION_STDOUT_DEV'] && STDOUT.stat.ino.to_s == ENV['RPGMR_ISOLATION_STDOUT_INO'])
check.call('stdio.stderr', STDERR.stat.dev.to_s == ENV['RPGMR_ISOLATION_STDERR_DEV'] && STDERR.stat.ino.to_s == ENV['RPGMR_ISOLATION_STDERR_INO'])
check.call('threads.live_owner', !Thread.list.any? { |thread| thread[:rpgmr_isolation_owner] == 'A' })

# Release only the synthetic finalizer owner, after testing the global leak.
# This deliberately forces any stale A finalizer while B is active.
$rpgmr_isolation_finalizer_owner = nil if defined?($rpgmr_isolation_finalizer_owner)
GC.start
GC.start
sleep 0.08
events = File.exist?(root + '/events.log') ? File.read(root + '/events.log') : ''
check.call('threads.late_callback', !events.include?('A_THREAD|B_RUNNING'))
check.call('finalizers.late_callback', !events.include?('A_FINALIZER|B_RUNNING'))
failures = checks.select { |item| !item[1] }.map { |item| item[0] }
puts 'B_RESULT ruby=' + RUBY_VERSION + ' checks=' + checks.size.to_s + ' leaks=' + failures.size.to_s
raise 'session contamination: ' + failures.join(',') unless failures.empty?
puts 'B_ISOLATED'
if ENV['RPGMR_ISOLATION_EXTENDED']
  ENV['RPGMR_ISOLATION_NATIVE_OWNER'] = 'B'
  eval(File.read(ENV['RPGMR_ISOLATION_EXTENDED']))
end
# B also seeds independent state: the next A must prove it did not inherit B.
::String.class_eval { def rpgmr_isolation_B_string; 'B'; end }
::Kernel.module_eval { def rpgmr_isolation_B_kernel; 'B'; end }
::Object.class_eval { def rpgmr_isolation_B_object; 'B'; end }
::Object.const_set(:RPGMRIsolationBConstant, 'B')
$rpgmr_isolation_B_global = 'B'
$LOADED_FEATURES << 'rpgmr_isolation_B_feature.rb'
$LOAD_PATH.unshift(root + '/b_lib')
ENV['RPGMR_ISOLATION_B'] = 'B'
Dir.chdir(root + '/b_cwd')
callbacks = Module.new
::Object.const_set(:RPGMRIsolationBCallbacks, callbacks)
callbacks.module_eval do
  def self.trace(root, kind)
    File.open(root + '/events.log', 'a') { |file| file.puts(kind + '|' + File.read(root + '/phase.txt')) }
  end
  def self.finalizer(root); proc { |id| trace(root, 'B_FINALIZER') }; end
end
at_exit { ::RPGMRIsolationBCallbacks.trace(root, 'B_AT_EXIT') }
$rpgmr_isolation_B_finalizer_owner = Object.new
ObjectSpace.define_finalizer($rpgmr_isolation_B_finalizer_owner, ::RPGMRIsolationBCallbacks.finalizer(root))
thread = Thread.new do
  Thread.current[:rpgmr_isolation_owner] = 'B'
  loop do
    if File.read(root + '/phase.txt') == 'A_RUNNING'
      ::RPGMRIsolationBCallbacks.trace(root, 'B_THREAD')
      break
    end
    sleep 0.005
  end
end
deadline = Time.now + 0.5
until thread[:rpgmr_isolation_owner] == 'B'
  raise 'B thread did not become ready' if Time.now > deadline
  Thread.pass
end
