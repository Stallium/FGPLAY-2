# MRI31 private VM-signal policy; no game/user data.
module RPGMRPolicyFixture
  def self.check(name, condition)
    File.open(ENV.fetch('RPGMR_STDIO_ROOT') + '/policy-results', 'a') { |f| f.puts('POLICY_CHECK ' + name + ' ' + (condition ? 'PASS' : 'FAIL')) }
    raise 'Policy check failed: ' + name unless condition
  end
  def self.fresh
    check('fresh-global', !defined?($rpgmr_policy_A))
    check('fresh-constant', !Object.const_defined?(:RPGMR_POLICY_A))
    check('private-filenos', [STDIN.fileno, STDOUT.fileno, STDERR.fileno] == [0, 1, 2])
    check('private-read', STDIN.gets == "alpha\n")
    $rpgmr_policy_A = true
    Object.const_set(:RPGMR_POLICY_A, true)
  end
  def self.reject(name)
    rejected = false
    begin; yield; rescue Errno::ENOTSUP; rejected = true; end
    check(name, rejected)
  end
  def self.normal
    fresh
    pid = Process.pid
    check('sig0-self', Process.kill(0, pid) == 1)
    Thread.abort_on_exception = false
    Thread.report_on_exception = false if Thread.respond_to?(:report_on_exception=)
    gc_objects = (0...1024).map { |i| ['object-' + i.to_s, i] }
    GC.start
    compact = GC.respond_to?(:compact)
    GC.compact if compact
    File.open(ENV.fetch('RPGMR_STDIO_ROOT') + '/policy-results', 'a') { |f| f.puts('DIALECT_GC_COMPACT supported=' + (compact ? '1' : '0')) }
    check('GC-data-intact', gc_objects[511] == ['object-511', 511])
    native_return = Thread.new { 42 }; check('worker-return', native_return.value == 42)
    raised = false
    native_error = Thread.new { raise 'synthetic-worker' }
    begin; native_error.join; rescue RuntimeError => e; raised = (e.message == 'synthetic-worker'); end
    check('worker-raise-rescued', raised && !native_error.alive?)
    native_kill = Thread.new { sleep 60 }; Thread.pass; native_kill.kill; native_kill.join
    check('worker-kill', !native_kill.alive?)
    r, w = IO.pipe
    blocked = Thread.new { r.read(1) }; 200.times { break if blocked.status == 'sleep'; sleep 0.001 }; blocked.kill; blocked.join
    check('worker-blockedIO-cancelled', !blocked.alive?);r.close;w.close
    STDOUT.sync = true; STDERR.sync = true
    check('private-output', STDOUT.write('DIALECT-OUT|') == 12)
    check('private-error', STDERR.write('DIALECT-ERR|') == 12)
    received = []
    old = Signal.trap('USR1') { received << Thread.current.object_id }
    check('USR1-main-return', Process.kill('USR1', pid) == 1)
    check('USR1-main-handler', received == [Thread.main.object_id])
    thread = Thread.new { Process.kill('SIGUSR1', pid) }
    check('USR1-worker-return', thread.value == 1)
    200.times { break if received.length == 2; sleep 0.001 }
    check('USR1-worker-handler-main-context', received == [Thread.main.object_id, Thread.main.object_id])
    Signal.trap('USR1', 'IGNORE')
    check('IGNORE-no-handler', Process.kill('USR1', pid) == 1 && received.length == 2)
    Signal.trap('USR1', old)
    old_int = Signal.trap('INT', 'DEFAULT')
    interrupted = false
    begin
      Process.kill('INT', pid)
    rescue Interrupt => e
      legacy18 = RUBY_VERSION.split('.')[0, 2].join('.') == '1.8'
      interrupted = legacy18 ? e.signo.nil? : (e.signo == Signal.list.fetch('INT'))
      File.open(ENV.fetch('RPGMR_STDIO_ROOT') + '/INT-contract', 'a') { |f| f.puts('class=' + e.class.to_s + ' signo=' + e.signo.inspect + ' contract=' + (legacy18 ? 'legacy-nil-getter' : 'SIGINT')) }
    end
    check('DEFAULT-INT-rescued', interrupted)
    Signal.trap('INT', old_int)
    reject('group-negative-signal') { Process.kill(-Signal.list.fetch('USR1'), pid) }
    reject('group-pid0') { Process.kill('USR1', 0) }
    reject('foreign-pid') { Process.kill('USR1', pid + 100000) }
    reject('KILL-reserved') { Process.kill('KILL', pid) }
    reject('STOP-reserved') { Process.kill('STOP', pid) }
    reject('SEGV-reserved') { Process.kill('SEGV', pid) }
    reader, writer = IO.pipe
    reader.close
    broken_pipe = false
    begin; writer.write('synthetic-pipe'); writer.flush; rescue Errno::EPIPE; broken_pipe = true; ensure; writer.close; end
    check('closed-pipe-EPIPE', broken_pipe)
    check('continued-after-EPIPE', 6 * 7 == 42)
  end
  def self.term
    fresh
    Signal.trap('TERM', 'DEFAULT')
    File.open(ENV.fetch('RPGMR_STDIO_ROOT') + '/term-marker', 'w') { |f| f.write('before-self-TERM') }
    Process.kill('TERM', Process.pid)
    check('TERM-must-not-return', false)
  end
end

module RPGMRPolicyFixture
  class << self
    alias normal_without_diagnostic normal
    def normal
      begin
        normal_without_diagnostic
      rescue Exception => e
        File.open(ENV.fetch('RPGMR_STDIO_ROOT') + '/exception-diagnostic', 'w') do |f|
          f.puts(e.class.to_s + ': ' + e.message.to_s)
          f.puts((e.backtrace || []).join("\n"))
        end
        raise
      end
    end
  end
end
