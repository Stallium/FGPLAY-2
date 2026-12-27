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
    begin; Process.kill('INT', pid); rescue Interrupt => e; interrupted = (e.signo == Signal.list.fetch('INT')); end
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
