# Synthetic Ruby 1.8 semantics only. Bounded Ruby loops; host owns the 30s cap.
$stdout.sync = true
raise 'wrong MRI family' unless RUBY_VERSION =~ /^1\.8\./
puts "SCHEDULER18_VERSION #{RUBY_VERSION}"
def scheduler_assert(name, condition, detail)
  raise "#{name}: #{detail}" unless condition
  puts "SCHEDULER18_CASE name=#{name} PASS #{detail}"
end

# No explicit yield inside these CPU loops. Both workers must make meaningful
# progress before either finishes, rather than merely run serially to completion.
iterations = 400000
counts = [0, 0]
ready = [false, false]
start = false
first_finish_other = nil
cpu = (0..1).map do |index|
  Thread.new do
    ready[index] = true
    Thread.pass until start
    while counts[index] < iterations
      counts[index] += 1
    end
    first_finish_other = counts[1 - index] if first_finish_other.nil?
  end
end
Thread.pass until ready.all? { |value| value }
start = true
cpu.each { |thread| thread.join }
scheduler_assert('cpu-fairness', counts == [iterations, iterations] &&
  first_finish_other >= iterations / 40,
  "counts=#{counts.join(',')} other_at_first_finish=#{first_finish_other}")

passes = [0, 0]
(0..1).map do |index|
  Thread.new { 40.times { passes[index] += 1; Thread.pass } }
end.each { |thread| thread.join }
scheduler_assert('pass', passes == [40, 40], "counts=#{passes.join(',')}")

slept = false
sleeper = Thread.new { sleep 0.002; slept = true; :slept }
scheduler_assert('sleep', sleeper.value == :slept && slept, 'completed=1')

reader, writer = IO.pipe
payload = ('pipe-data-0123456789\n' * 512)
received = ''
read_thread = Thread.new do
  begin
    loop { received << reader.readpartial(257) }
  rescue EOFError
  ensure
    reader.close
  end
end
write_thread = Thread.new do
  begin
    16.times do |index|
      writer.write(payload[index * (payload.length / 16), payload.length / 16])
      Thread.pass
    end
  ensure
    writer.close
  end
end
write_thread.join
read_thread.join
scheduler_assert('pipe', received == payload, "bytes=#{received.length}")

entered = false
ensures = 0
victim = Thread.new do
  begin
    entered = true
    loop { Thread.pass; sleep 0.001 }
  ensure
    ensures += 1
  end
end
Thread.pass until entered
victim.kill
victim.join
scheduler_assert('kill-ensure', ensures == 1 && !victim.alive?, "ensure_count=#{ensures}")

# A runnable peer is kept alive with explicit yields before the critical region.
peer_count = 0
stop_peer = false
peer = Thread.new do
  until stop_peer
    peer_count += 1
    Thread.pass if peer_count % 4000 == 0
  end
end
Thread.pass until peer_count > 0
critical_before = nil
critical_after = nil
begin
  Thread.critical = true
  critical_before = peer_count
  index = 0
  index += 1 while index < 200000
  critical_after = peer_count
ensure
  Thread.critical = false
  stop_peer = true
end
peer.join
scheduler_assert('critical', critical_before == critical_after,
  "peer_before=#{critical_before} peer_after=#{critical_after}")

old_abort = Thread.abort_on_exception
Thread.abort_on_exception = false
error_thread = Thread.new { raise RuntimeError, 'scheduler18-known-join-error' }
joined_error = nil
begin
  error_thread.join
rescue RuntimeError => error
  joined_error = error.message
ensure
  Thread.abort_on_exception = old_abort
end
scheduler_assert('join-error', joined_error == 'scheduler18-known-join-error', 'propagated=1')
puts 'SCHEDULER18_SEMANTICS PASS'
