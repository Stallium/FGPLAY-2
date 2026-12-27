# Synthetic ENV fixture. Ruby 1.8-compatible syntax.
# Load in each fresh VM, then invoke individual methods from protected evals.
# Native host seeds/writes are described in SPEC.md; no pending runtime API
# name is assumed. Never log host environment contents.
module RPGMREnvFuture
  PREFIX = 'RPGMR_ENV_'
  def self.check(name, result)
    puts 'ENV_CHECK ' + name + ' ' + (result ? 'PASS' : 'FAIL')
    raise 'ENV fixture failed: ' + name unless result
  end
  def self.observe(name)
    begin
      value = yield
      text = value.kind_of?(Exception) ? value.class.to_s : value.inspect
      puts 'ENV_ORACLE ' + name + ' ' + text
    rescue Exception => error
      puts 'ENV_ORACLE ' + name + ' raises=' + error.class.to_s
    end
  end
  def self.raises(name, expected)
    error = nil
    begin
      yield
    rescue Exception => caught
      error = caught
    end
    check(name, error && error.kind_of?(expected))
  end
  def self.capture_a
    @baseline = ENV.to_hash
    check('A.capture.replaced', ENV[PREFIX + 'REPLACED'] == 'HOST0')
    check('A.capture.deleted', ENV[PREFIX + 'HOST_DELETED'] == 'KEEP0')
    check('A.capture.new_absent', ENV[PREFIX + 'HOST_NEW'].nil?)
    @retained = [ENV[PREFIX + 'REPLACED'], ENV.keys, ENV.values, ENV.to_a, ENV.to_hash]
    @expected_retained = Marshal.dump(@retained)
    puts 'ENV_STAGE A_CAPTURED'
  end
  def self.check_a_interleave
    check('A.host_replace_invisible', ENV[PREFIX + 'REPLACED'] == 'HOST0')
    check('A.host_delete_invisible', ENV[PREFIX + 'HOST_DELETED'] == 'KEEP0')
    check('A.host_create_invisible', ENV[PREFIX + 'HOST_NEW'].nil?)
    check('A.enumeration_snapshot_stable', ENV.to_hash == @baseline)
    pairs = {}; ENV.each_pair { |k,v| pairs[k] = v }
    check('A.each_snapshot_stable', pairs == @baseline)
    GC.start
    check('A.retained_reads_stable', Marshal.dump(@retained) == @expected_retained)
    puts 'ENV_STAGE A_INTERLEAVE_VERIFIED'
  end
  def self.step(name)
    key = PREFIX + 'GUEST_NEW'
    case name
    when 'assign'
      check('assign.result', ENV.send(:[]=, key, 'GUEST0') == 'GUEST0')
      check('assign.read', ENV[key] == 'GUEST0')
      check('assign.empty', ENV.send(:[]=, key, '') == '' && ENV[key] == '')
      k = (PREFIX + 'INPUT_COPY').dup; v = 'VALUE_COPY'.dup
      ENV[k] = v; k.replace('CHANGED'); v.replace('CHANGED')
      check('assign.copies_input', ENV[PREFIX + 'INPUT_COPY'] == 'VALUE_COPY')
      check('assign.store_alias', ENV.store(key, 'STORED') == 'STORED' && ENV[key] == 'STORED')
    when 'delete'
      check('delete.existing', ENV.delete(key) == 'STORED' && ENV[key].nil?)
      check('delete.absent', ENV.delete(key).nil?)
      ENV[key] = 'REMOVE'
      check('assign.nil_deletes', ENV.send(:[]=, key, nil).nil? && ENV[key].nil?)
      # Legacy delete block return differs; compare with same-dialect oracle.
      observe('delete.missing_block') { ENV.delete(key) { |missing| missing == key ? 'BLOCK' : 'BAD' } }
    when 'fetch'
      ENV[key] = 'PRESENT'
      check('fetch.present', ENV.fetch(key) == 'PRESENT')
      missing = PREFIX + 'MISSING'
      check('fetch.default', ENV.fetch(missing, 'DEFAULT') == 'DEFAULT')
      check('fetch.block', ENV.fetch(missing) { |k| k == missing ? 'BLOCK' : 'BAD' } == 'BLOCK')
      raises('fetch.missing_raises', IndexError) { ENV.fetch(missing) }
      observe('fetch.missing_error') { ENV.fetch(missing) }
      observe('fetch.block_over_default') { ENV.fetch(missing, 'DEFAULT') { 'BLOCK' } }
    when 'enumeration'
      expected = ENV.to_hash
      pairs = {}; ENV.each_pair { |k,v| pairs[k] = v }
      check('enumeration.each_pair', pairs == expected)
      pairs = {}; ENV.each { |k,v| pairs[k] = v }
      check('enumeration.each', pairs == expected)
      keys = []; ENV.each_key { |k| keys << k }
      values = []; ENV.each_value { |v| values << v }
      check('enumeration.each_key', keys.sort == expected.keys.sort)
      check('enumeration.each_value', values.sort == expected.values.sort)
      check('enumeration.arrays', ENV.to_a.sort == expected.to_a.sort)
      check('enumeration.size', ENV.size == expected.size && ENV.length == expected.size)
      check('enumeration.membership', ENV.has_key?(key) && ENV.include?(key) && ENV.has_value?('PRESENT'))
      copy = ENV.to_hash; copy[key] = 'LOCAL_ONLY'
      check('enumeration.hash_detached', ENV[key] == 'PRESENT')
      observe('enumeration.read_frozen') { ENV[key].frozen? }
      observe('enumeration.keys_frozen') { ENV.keys.all? { |k| k.frozen? } }
    when 'update'
      check('update.identity', ENV.update({key => 'UPDATE', PREFIX + 'MERGE' => 'M'}).equal?(ENV))
      check('update.values', ENV[key] == 'UPDATE' && ENV[PREFIX + 'MERGE'] == 'M')
      calls = []
      ENV.update({key => 'NEW', PREFIX + 'BLOCK_NEW' => 'NEW'}) do |k,old,v|
        calls << [k,old,v]; old ? old + '+' + v : v
      end
      observe('update.block_calls') { calls.sort }
      observe('update.block_result') { [ENV[key], ENV[PREFIX + 'BLOCK_NEW']] }
      if RUBY_VERSION.split('.')[0].to_i >= 3
        check('update.merge_alias_present', ENV.respond_to?(:merge!))
        check('update.merge_alias', ENV.merge!({key => 'MERGED'}).equal?(ENV) && ENV[key] == 'MERGED')
      else
        # MRI18/19 register ENV.update but do not register the ENV.merge!
        # alias. Preserve this source contract instead of inventing parity.
        check('update.merge_alias_absent_legacy', !ENV.respond_to?(:merge!))
      end
    when 'clear'
      check('clear.identity', ENV.clear.equal?(ENV))
      check('clear.empty', ENV.empty? && ENV.size == 0 && ENV.to_hash == {})
      # Native HOST_CHECK must run immediately after this protected eval,
      # before replace or any host cleanup could conceal host destruction.
    when 'replace'
      check('replace.identity', ENV.replace({key => 'ONLY'}).equal?(ENV))
      check('replace.exact', ENV.to_hash == {key => 'ONLY'})
      check('replace.self', ENV.replace(ENV).equal?(ENV) && ENV[key] == 'ONLY')
      check('replace.remove_previous', ENV.replace({PREFIX + 'FINAL' => 'F'}).equal?(ENV) && ENV[key].nil?)
    when 'validation'
      nulkey = PREFIX + 'BAD' + "\0" + 'KEY'
      raises('NUL.get', ArgumentError) { ENV[nulkey] }
      raises('NUL.fetch', ArgumentError) { ENV.fetch(nulkey) }
      raises('NUL.set_name', ArgumentError) { ENV[nulkey] = 'V' }
      raises('NUL.set_value', ArgumentError) { ENV[key] = "V\0X" }
      raises('NUL.delete', ArgumentError) { ENV.delete(nulkey) }
      raises('type.get', TypeError) { ENV[Object.new] }
      raises('type.set_value', TypeError) { ENV[key] = Object.new }
      observe('invalid.empty_name') { ENV[''] = 'V' }
      observe('invalid.equals_name') { ENV['A=B'] = 'V' }
      if defined?(::Encoding)
        # No NUL: distinguish an encoding check from the universal NUL check.
        ascii_incompatible = [0x41,0x42].pack('C*').force_encoding('UTF-16LE')
        if RUBY_VERSION.split('.')[0].to_i >= 3
          raises('encoding.name_incompatible', ArgumentError) { ENV[ascii_incompatible] }
          raises('encoding.value_incompatible', ArgumentError) { ENV[key] = ascii_incompatible }
        else
          observe('encoding.legacy_name_incompatible') { ENV[ascii_incompatible] }
          observe('encoding.legacy_value_incompatible') { ENV[key] = ascii_incompatible; ENV[key].unpack('C*') }
        end
        bytes = [0x63,0x61,0x66,0xC3,0xA9].pack('C*').force_encoding('UTF-8')
        ENV[key] = bytes
        check('encoding.byte_roundtrip', ENV[key].unpack('C*') == bytes.unpack('C*'))
        observe('encoding.read_metadata') { [ENV[key].encoding.name, ENV[key].valid_encoding?, ENV[key].frozen?] }
        invalid = [0xFF].pack('C*').force_encoding('UTF-8')
        observe('encoding.invalid_utf8_value') { ENV[key] = invalid; [ENV[key].unpack('C*'), ENV[key].encoding.name] }
      else
        puts 'ENV_SKIP encoding Ruby18_has_no_Encoding'
      end
    when 'retention'
      @retained = []
      64.times do |i|
        value = ('X' * (4096 + i)) + i.to_s
        ENV[key] = value
        @retained << ENV[key] << ENV.to_hash << ENV.to_a
      end
      GC.start
      check('retention.old_strings', @retained[0].size == 4097 && @retained[0][-1,1] == '0')
      check('retention.last_string', ENV[key].size == 4161)
    else
      raise 'Unknown fixture step'
    end
    puts 'ENV_STAGE A_STEP_' + name
  end
  def self.check_b
    check('B.host_replace_visible', ENV[PREFIX + 'REPLACED'] == 'HOST1' * 1024)
    check('B.host_create_visible', ENV[PREFIX + 'HOST_NEW'] == 'CREATED1')
    check('B.host_delete_visible', ENV[PREFIX + 'HOST_DELETED'].nil?)
    ['GUEST_NEW','INPUT_COPY','MERGE','BLOCK_NEW','FINAL'].each do |suffix|
      check('B.guest_absent.' + suffix, ENV[PREFIX + suffix].nil?)
    end
      puts 'ENV_STAGE B_VERIFIED'
  end
end

# Synthetic diagnostic only: preserve failing validation, report exact Ruby error.
module RPGMREnvFuture
  class << self
    alias_method :diagnostic_original_step, :step
    def step(name)
      if name == 'validation'
        ['UTF-16LE','UTF-8'].each do |encoding_name|
          begin
            encoding = Encoding.find(encoding_name)
            STDERR.puts('ENCODING_PROBE name=' + encoding_name + ' found=' + encoding.name)
            value = [0x41,0x42].pack('C*').force_encoding(encoding_name)
            STDERR.puts('ENCODING_FORCE name=' + encoding_name + ' found=' + value.encoding.name)
          rescue Exception => error
            STDERR.puts('ENCODING_PROBE_ERROR name=' + encoding_name + ' class=' + error.class.to_s + ' message=' + error.message.to_s)
          end
        end
        begin
          diagnostic_original_step(name)
        rescue Exception => error
          STDERR.puts('ENV_DIAGNOSTIC_ERROR class=' + error.class.to_s + ' message=' + error.message.to_s)
          raise
        end
      else
        diagnostic_original_step(name)
      end
    end
  end
end
