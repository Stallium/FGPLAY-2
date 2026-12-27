# Synthetic Ruby source only; compatible MRI18/19/31. Real require path.
require 'zlib'
raise 'builtin zlib unavailable' unless Zlib::Inflate.inflate(Zlib::Deflate.deflate('BUILTIN')) == 'BUILTIN'
require 'stringio'
raise 'builtin stringio unavailable' unless StringIO.new('BUILTIN').read == 'BUILTIN'
require 'strscan'
raise 'builtin strscan unavailable' unless StringScanner.new('abc').scan(/abc/) == 'abc'
if RUBY_VERSION.split('.')[0].to_i >= 3
  # FGplay 2 builds Ruby 3.1 without its openssl extension (no OpenSSL at all).
  begin
    require 'openssl'
    raise 'openssl unexpectedly available'
  rescue LoadError
  end
end
path = ENV['RPGMR_NATIVE_FIXTURE']
raise 'native fixture missing' unless path && File.file?(path)
[path, path.sub(/\.bundle$/, '.so')].each do |candidate|
  raise 'native fixture alias missing' unless File.file?(candidate)
  begin
    require candidate
    raise 'native require unexpectedly accepted'
  rescue LoadError => error
    raise 'wrong native denial: ' + error.message unless error.message =~ /native libraries are disabled/i
    File.open('native-require-results', 'ab') { |f| f.write("DENIED|" + candidate + "\n") }
  end
end
File.open('builtin-require-results', 'wb') { |f| f.write(RUBY_VERSION.split('.')[0].to_i >= 3 ? 'zlib|stringio|strscan|no-openssl' : 'zlib|stringio|strscan') }
at_exit do
  File.open('at-exit-marker', 'wb') { |f| f.write('FINALIZER-RAN') }
  raise 'RPGMR_SYNTHETIC_AT_EXIT_ERROR' if ENV['RPGMR_CLEANUP_SCENARIO'] == 'at-exit-error'
end
