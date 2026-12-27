# Synthetic Ruby1.9 encoding package fixture. Loadable; no ENV/files/game assets.
# Default session mode requires static enc/... features already provided.
module RPGMREncCapabilities
  ENCODINGS = [
    ['UTF-16LE', :UTF_16LE, []],
    ['UTF-16BE', :UTF_16BE, ['UCS-2BE']],
    ['UTF-32LE', :UTF_32LE, ['UCS-4LE']],
    ['UTF-32BE', :UTF_32BE, ['UCS-4BE']],
    ['Windows-1252', :Windows_1252, ['CP1252']],
    ['Shift_JIS', :SHIFT_JIS, []],
    ['ISO-8859-1', :ISO_8859_1, ['ISO8859-1']]
  ]
  FEATURES = ['enc/utf_16le','enc/utf_16be','enc/utf_32le','enc/utf_32be',
              'enc/shift_jis','enc/iso_8859_1',
              'enc/trans/utf_16_32','enc/trans/single_byte','enc/trans/japanese_sjis']
  def self.check(name, value)
    puts 'ENC_CHECK ' + name + ' ' + (value ? 'PASS' : 'FAIL')
    raise 'Encoding capability failed: ' + name unless value
  end
  def self.defaults
    [Encoding.default_external.name, Encoding.default_internal && Encoding.default_internal.name]
  end
  def self.invalid(name, klass)
    caught=nil
    begin
      yield
    rescue Exception => error
      caught=error
    end
    puts 'ENC_ERROR ' + name + ' class=' + (caught ? caught.class.to_s : 'none')
    check(name, caught && caught.kind_of?(klass))
  end
  def self.run(owner, mode, expected_defaults=nil)
    raise 'mode must be session or oracle' unless ['session','oracle'].include?(mode)
    check('dialect19', RUBY_VERSION.index('1.9.') == 0)
    check('fresh_encoding_marker', !Encoding.const_defined?(:RPGMRCapabilitySessionOwner))
    initial=defaults
    puts 'ENC_INITIAL_DEFAULTS owner=' + owner + ' tuple=' + initial.inspect
    if owner == 'B'
      check('B.expected_defaults_supplied', expected_defaults.kind_of?(Array) && expected_defaults.size==2)
      check('B.defaults_fresh', initial == expected_defaults)
    end
    retained=[]
    # In session mode TRUE means accidentally loaded another image/file;
    # static package provisions must make the very first require return false.
    FEATURES.each do |feature|
      begin
        first=require(feature)
        puts 'ENC_REQUIRE feature=' + feature + ' first=' + first.to_s
        check('provided.' + feature, first == false) if mode == 'session'
        check('require_repeat.' + feature, require(feature) == false)
      rescue LoadError => error
        puts 'ENC_PACKAGE_MISSING feature=' + feature + ' class=' + error.class.to_s
        raise
      end
    end
    names=Encoding.list.map { |encoding| encoding.name }
    check('list.unique', names.uniq.size == names.size)
    ENCODINGS.each do |name,constant,aliases|
      found=Encoding.find(name)
      check('list.' + name, names.include?(name))
      check('canonical.' + name, found.name == name)
      check('casefold.' + name, Encoding.find(name.downcase).equal?(found))
      check('constant.' + name, Encoding.const_defined?(constant) && Encoding.const_get(constant).equal?(found))
      aliases.each do |alternative|
        check('alias.' + alternative, Encoding.aliases[alternative] == name && Encoding.find(alternative).equal?(found))
      end
    end
    # SJIS is the Windows-31J alias in MRI19, NOT Shift_JIS. Preserve this.
    check('alias.SJIS', Encoding.aliases['SJIS']=='Windows-31J' && Encoding.find('SJIS').name=='Windows-31J')
    check('alias.CP932', Encoding.find('CP932').equal?(Encoding.find('Windows-31J')))
    utf8=Encoding.find('UTF-8')
    latin=[0x63,0x61,0x66,0xC3,0xA9,0x20,0xE2,0x82,0xAC].pack('C*').force_encoding(utf8)
    accents=[0x63,0x61,0x66,0xC3,0xA9].pack('C*').force_encoding(utf8)
    japanese=[0xE3,0x81,0x82,0xE3,0x81,0x84].pack('C*').force_encoding(utf8)
    pairs=[
      ['UTF-16LE', latin, [0x63,0,0x61,0,0x66,0,0xE9,0,0x20,0,0xAC,0x20]],
      ['UTF-16BE', latin, [0,0x63,0,0x61,0,0x66,0,0xE9,0,0x20,0x20,0xAC]],
      ['UTF-32LE', latin, [0x63,0,0,0,0x61,0,0,0,0x66,0,0,0,0xE9,0,0,0,0x20,0,0,0,0xAC,0x20,0,0]],
      ['UTF-32BE', latin, [0,0,0,0x63,0,0,0,0x61,0,0,0,0x66,0,0,0,0xE9,0,0,0,0x20,0,0,0x20,0xAC]],
      ['Windows-1252',latin,[0x63,0x61,0x66,0xE9,0x20,0x80]],
      ['Shift_JIS',japanese,[0x82,0xA0,0x82,0xA2]],
      ['ISO-8859-1',accents,[0x63,0x61,0x66,0xE9]]
    ]
    4.times do |cycle|
      pairs.each do |name,source,bytes|
        encoding=Encoding.find(name)
        encoded=source.encode(encoding)
        check('bytes.' + name + '.' + cycle.to_s, encoded.unpack('C*')==bytes)
        check('target.' + name + '.' + cycle.to_s, encoded.encoding.equal?(encoding) && encoded.valid_encoding?)
        decoded=encoded.encode(utf8)
        check('roundtrip.' + name + '.' + cycle.to_s, decoded==source && decoded.encoding.equal?(utf8))
        retained << encoded << decoded
      end
      GC.start
    end
    invalid('invalid.UTF8',Encoding::InvalidByteSequenceError) do
      [0xC3,0x28].pack('C*').force_encoding('UTF-8').encode('UTF-16LE')
    end
    invalid('invalid.UTF16LE',Encoding::InvalidByteSequenceError) do
      [0x41].pack('C*').force_encoding('UTF-16LE').encode('UTF-8')
    end
    invalid('invalid.Shift_JIS',Encoding::InvalidByteSequenceError) do
      [0x82].pack('C*').force_encoding('Shift_JIS').encode('UTF-8')
    end
    invalid('undefined.ISO8859_1',Encoding::UndefinedConversionError) do
      [0xE2,0x82,0xAC].pack('C*').force_encoding('UTF-8').encode('ISO-8859-1')
    end
    invalid('unknown.Encoding',ArgumentError) { Encoding.find('RPGMR_UNKNOWN_ENCODING') }
    check('retained.count', retained.size==56)
    check('retained.after_GC',retained.all? { |value| value.valid_encoding? })
    Encoding.const_set(:RPGMRCapabilityRetainedStrings,retained)
    Encoding.const_set(:RPGMRCapabilitySessionOwner,owner)
    # Mutation differentiates session reset from merely doing lookups in B.
    changed=['Windows-1252','UTF-16BE'].find { |name| name != initial[0] }
    Encoding.default_external=Encoding.find(changed)
    Encoding.default_internal=Encoding.find('UTF-8')
    check('defaults.mutated',defaults != initial)
    puts 'ENC_CAPABILITIES_PASS owner=' + owner + ' initial=' + initial.inspect
    initial
  end
end
RPGMREncCapabilities.run(ARGV.shift || 'A', ARGV.shift || 'session') if __FILE__==$0
