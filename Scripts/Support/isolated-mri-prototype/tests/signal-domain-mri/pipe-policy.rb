# Explicit distinction: Process.kill PIPE is VM delivery; native EPIPE is host policy.
module RPGMRPolicyFixture
  def self.check(name, condition)
    File.open(ENV.fetch('RPGMR_STDIO_ROOT') + '/policy-results', 'a') { |f| f.puts('POLICY_CHECK ' + name + ' ' + (condition ? 'PASS' : 'FAIL')) }
    raise 'Pipe policy check failed: ' + name unless condition
  end
  def self.normal
    check('fresh-global', !defined?($rpgmr_policy_A))
    check('fresh-constant', !Object.const_defined?(:RPGMR_POLICY_A))
    check('private-filenos', [STDIN.fileno, STDOUT.fileno, STDERR.fileno] == [0, 1, 2])
    check('private-read', STDIN.gets == "alpha\n")
    $rpgmr_policy_A = true; Object.const_set(:RPGMR_POLICY_A, true)
    events = []
    old = Signal.trap('PIPE') { events << Thread.current.object_id }
    check('self-PIPE-main-return', Process.kill('PIPE', Process.pid) == 1)
    check('self-PIPE-main-handler', events == [Thread.main.object_id])
    worker = Thread.new { Process.kill('PIPE', Process.pid) }
    check('self-PIPE-worker-return', worker.value == 1)
    200.times { break if events.length == 2; sleep 0.001 }
    check('self-PIPE-worker-handler-main', events == [Thread.main.object_id, Thread.main.object_id])
    reader, writer = IO.pipe; writer.sync = true; reader.close
    epipe = false
    begin; writer.write('host-native-PIPE'); rescue Errno::EPIPE; epipe = true; ensure; writer.close; end
    check('native-closed-pipe-EPIPE', epipe)
    20.times { Thread.pass }
    check('native-PIPE-no-VM-handler', events.length == 2)
    Signal.trap('PIPE', 'IGNORE')
    check('self-PIPE-IGNORE', Process.kill('PIPE', Process.pid) == 1 && events.length == 2)
    Signal.trap('PIPE', old)
  end
end
