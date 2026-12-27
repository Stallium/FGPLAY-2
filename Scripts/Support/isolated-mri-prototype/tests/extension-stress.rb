# Loaded separately by each synthetic game; Ruby1.8-compatible syntax.
# No user assets, network, C++ binding or external package installation.
owner = ENV.fetch('RPGMR_ISOLATION_NATIVE_OWNER')
root = ENV.fetch('RPGMR_ISOLATION_ROOT')
owned = []
features = (ENV['RPGMR_ISOLATION_EXTENSION_FEATURES'] || 'fiber,zlib,stringio,math,encoding').split(',')
if features.include?('fiber') && defined?(::Fiber)
  16.times do |index|
    fiber = ::Fiber.new do
      ::Fiber.yield(index)
      File.open(root + '/events.log', 'a') { |f| f.puts(owner + '_FIBER_RESUMED|' + File.read(root + '/phase.txt')) }
    end
    raise 'Fiber suspended fixture failed' unless fiber.resume == index
    owned << fiber
  end
  puts 'EXTENSION_STRESS owner=' + owner + ' feature=Fiber.suspended status=exercised count=16'
elsif features.include?('fiber')
  puts 'EXTENSION_STRESS owner=' + owner + ' feature=Fiber.suspended status=unsupported'
end
['zlib', 'stringio'].each do |feature|
  next unless features.include?(feature)
  begin
    require feature
    case feature
    when 'zlib'
      payload = 'RPGMR native fixture ' * 32
      raise 'zlib roundtrip failed' unless ::Zlib::Inflate.inflate(::Zlib::Deflate.deflate(payload)) == payload
      8.times { owned << ::Zlib::Deflate.new }
    when 'stringio'
      8.times do
        io = ::StringIO.new('RPGMR')
        raise 'StringIO read failed' unless io.read == 'RPGMR'
        io.rewind;owned << io
      end
    end
    puts 'EXTENSION_STRESS owner=' + owner + ' feature=' + feature + ' status=exercised'
  rescue LoadError
    puts 'EXTENSION_STRESS owner=' + owner + ' feature=' + feature + ' status=unsupported'
  end
end
if features.include?('math')
  raise 'Math built-in failed' unless (::Math.sqrt(81) - 9).abs < 0.00001
  puts 'EXTENSION_STRESS owner=' + owner + ' feature=Math status=exercised'
end
if features.include?('encoding')
  names = [:UTF_8, :Windows_1252, :Windows_31J, :UTF_16LE]
  available = defined?(::Encoding) && names.all? { |name| ::Encoding.const_defined?(name) }
  if available
    utf8 = ::Encoding.const_get(:UTF_8)
    windows1252 = ::Encoding.const_get(:Windows_1252)
    windows31j = ::Encoding.const_get(:Windows_31J)
    utf16le = ::Encoding.const_get(:UTF_16LE)
    latin_bytes = [0x63, 0x61, 0x66, 0xC3, 0xA9, 0x20, 0xE2, 0x82, 0xAC]
    japanese_bytes = [0xE3, 0x81, 0x82, 0xE3, 0x81, 0x84]
    latin = latin_bytes.pack('C*').force_encoding(utf8)
    japanese = japanese_bytes.pack('C*').force_encoding(utf8)
    targets = [
      [latin, windows1252, [0x63, 0x61, 0x66, 0xE9, 0x20, 0x80]],
      [japanese, windows31j, [0x82, 0xA0, 0x82, 0xA2]],
      [latin, utf16le, [0x63, 0, 0x61, 0, 0x66, 0, 0xE9, 0, 0x20, 0, 0xAC, 0x20]]
    ]
    8.times do
      targets.each do |source, encoding, expected_bytes|
        encoded = source.encode(encoding)
        raise 'Encoding bytes failed: ' + encoding.name unless encoded.unpack('C*') == expected_bytes
        raise 'Encoding target failed: ' + encoding.name unless encoded.encoding == encoding
        decoded = encoded.encode(utf8)
        raise 'Encoding roundtrip failed: ' + encoding.name unless decoded == source && decoded.encoding == utf8
        owned << encoded << decoded
      end
    end
    puts 'EXTENSION_STRESS owner=' + owner + ' feature=Encoding.constants_and_roundtrip status=exercised pairs=3 repetitions=8 strings=48 encodings=UTF-8,Windows-1252,Windows-31J,UTF-16LE'
  elsif RUBY_VERSION.split('.')[0].to_i >= 3
    # MRI31 requires the compiled constants; missing symbols cannot masquerade
    # as an unsupported optional legacy extension.
    raise 'MRI31 Encoding constants are missing'
  else
    puts 'EXTENSION_STRESS owner=' + owner + ' feature=Encoding.constants_and_roundtrip status=unsupported'
  end
end
::Object.const_set(('RPGMRIsolationNativeStress' + owner).to_sym, owned)
