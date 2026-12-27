# Synthetic MRI19 workers only. All files/pipes belong to this child process.
Thread.report_on_exception = false if Thread.respond_to?(:report_on_exception=)
module RPGMRWorkersFixture
  def self.check(name, condition)
    File.open(ENV.fetch('RPGMR_STDIO_ROOT') + '/worker-results', 'a') { |f| f.puts('WORKER_CHECK ' + name + ' ' + (condition ? 'PASS' : 'FAIL')) }
    raise 'Worker check failed: ' + name unless condition
  end
  def self.wait_sleeping(thread)
    200.times { return if thread.status == 'sleep'; sleep 0.001 }
    raise 'Worker did not block within bounded wait'
  end
  def self.run
    check('fresh-global', !defined?($rpgmr_worker_session))
    check('fresh-constant', !Object.const_defined?(:RPGMR_WORKER_SESSION))
    Thread.abort_on_exception = false
    t = Thread.new { 41 }
    check('return-value', t.value == 41 && !t.alive?)
    raised = false
    t = Thread.new { raise 'synthetic-worker-error' }
    begin; t.join; rescue RuntimeError => e; raised = (e.message == 'synthetic-worker-error'); end
    check('raised-worker-joined', raised && !t.alive?)
    t = Thread.new { sleep 60 }
    wait_sleeping(t); t.kill; t.join
    check('killed-worker-joined', !t.alive?)
    reader, writer = IO.pipe
    t = Thread.new { reader.read(1) }
    wait_sleeping(t); t.kill; t.join
    check('blocked-io-cancelled', !t.alive?)
    reader.close; writer.close
    values = []
    12.times { |batch| threads = (0...8).map { |i| Thread.new { batch * 8 + i } }; values.concat(threads.map { |thread| thread.value }) }
    check('rapid-96-return-values', values == (0...96).to_a)
    rescued = false
    begin; raise 'ordinary-rescue'; rescue RuntimeError => e; rescued = (e.message == 'ordinary-rescue'); end
    check('ordinary-rescue', rescued)
    objects = (0...4096).map { |i| ['compact-' + i.to_s, i] }
    GC.start
    GC.compact if GC.respond_to?(:compact)
    check('gc-compact-data-preserved', objects[2048] == ['compact-2048', 2048])
    $rpgmr_worker_session = 'A'
    Object.const_set(:RPGMR_WORKER_SESSION, 'A')
  end
  def self.live
    @live = (0...6).map { Thread.new { sleep 60 } }
    @reader, @writer = IO.pipe
    @live << Thread.new { @reader.read(1) }
    @live.each { |thread| wait_sleeping(thread) }
    check('seven-workers-live-at-cleanup', @live.all? { |thread| thread.alive? })
  end
end
