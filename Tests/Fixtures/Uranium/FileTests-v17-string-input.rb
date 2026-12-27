# Extracted behavioral fixture for Pokemon Uranium 1.3.2 script 051,
# "FileTests v17". The production normalizer is gated by the complete script
# SHA-256 and exact surrounding source; this fixture proves the replacement
# keeps both Class#new modes without forwarding the caller's block to Ruby's
# constructor (the warning flood that stalled typing on iPhone).
class StringInput
  attr_reader :value

  def initialize(str)
    @value = str
    @closed = false
  end

  def close
    @closed = true
  end

  def closed?
    @closed
  end

  class << self
    def new(str)
      f = allocate
      f.send(:initialize, str)
      return f if !block_given?
      begin
        yield f
      ensure
        f.close if f
      end
    end
    alias open new
  end
end

plain = StringInput.new("plain")
raise "non-block constructor changed" unless plain.value == "plain"
raise "non-block constructor closed early" if plain.closed?

yielded = nil
result = StringInput.new("block") do |input|
  yielded = input
  :block_result
end
raise "block result changed" unless result == :block_result
raise "block object not yielded" unless yielded && yielded.value == "block"
raise "block object not closed" unless yielded.closed?

opened = nil
StringInput.open("open") { |input| opened = input }
raise "open alias changed" unless opened && opened.closed?

puts "uranium-string-input-fixture: PASS"
