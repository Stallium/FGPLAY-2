load "../../../ThirdParty/mkxp-z/scripts/preload/mkxp_wrap.rb"

accepted = 0
puts "[[RPGMR_REDIRECTED_STDOUT]] ordinary_ruby_output=stderr"
raw_stdout = IO.new(1, "w")
raw_stdout.sync = true
plain_writer = Thread.new do
  2_000.times do |index|
    begin
      raw_stdout.write("[[RPGMR_CONCURRENT_STDOUT]] index=#{index}\n")
    rescue Errno::EAGAIN, IOError
      # Telemetry temporarily makes the shared descriptor non-blocking. A
      # competing game writer may lose a diagnostic, but must never stall RGSS.
    end
  end
end

10_000.times do |index|
  accepted += 1 if System.telemetry("[[RPGMR_TELEMETRY_STRESS]] index=#{index}")
end

# Keep producing a low-rate heartbeat after the pipe reader resumes. This
# gives the event thread an opportunity to publish its cumulative drop marker
# without ever asking the RGSS thread to perform output I/O.
20.times do |index|
  System.telemetry("[[RPGMR_TELEMETRY_HEARTBEAT]] index=#{index} accepted=#{accepted}")
  sleep(0.05)
end

System.telemetry("[[RPGMR_TELEMETRY_DONE]] accepted=#{accepted} dropped=#{System.telemetry_dropped}")
plain_writer.join
