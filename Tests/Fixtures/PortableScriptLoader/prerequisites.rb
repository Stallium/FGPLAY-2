# Synthetic, bounded prerequisite probe; no user game scenes or assets.
def probe(label)
  value = yield
  System.puts('[PORTABLE_FIXTURE] ' + label + '=' + value.to_s)
end
probe('ruby') { RUBY_VERSION }
probe('platform') { System.platform }
gem 'timeout'
probe('timeout') { Timeout.timeout(2) { 41 + 1 } == 42 }
gem 'rubygems'
probe('rubygems') { Gem::Version.new('19.5.0') > Gem::Version.new('19.4.0') }
probe('rbconfig') { defined?(RbConfig::CONFIG) && RbConfig::CONFIG.is_a?(Hash) }
require 'zlib'
probe('zlib_roundtrip') { Zlib::Inflate.inflate(Zlib::Deflate.deflate('synthetic')) == 'synthetic' }
require 'socket'
# A swallowed require is not proof of TCP/socket support. No network is opened.
probe('socket_defined') { !!defined?(Socket) }
probe('tcp_defined') { !!defined?(TCPSocket) }
probe('http_get_available') { defined?(HTTPLite) && HTTPLite.respond_to?(:get) }
probe('http_download_available') { defined?(HTTPLite) && HTTPLite.respond_to?(:download) }
30.times { Graphics.update; Input.update }
System.puts('[PORTABLE_FIXTURE] PREREQUISITES_PASS_NO_GAME_MAIN')
exit
