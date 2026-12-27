#!/usr/bin/env ruby
# frozen_string_literal: true

require 'open3'
require 'rbconfig'
require 'socket'
require 'tmpdir'

ROOT = File.expand_path('..', __dir__)

def assert(condition, message)
  raise message unless condition
end

def source(relative_path)
  File.read(File.join(ROOT, relative_path))
end

def embedded_offline_ruby(binding_source)
  body = binding_source[
    /mkxp_net::refreshNetworkPolicyFromEnvironment\(\);.*?rb_eval_string\((.*?)\n\s*\);/m,
    1
  ]
  raise 'certified-offline Ruby surface not found' unless body

  body.scan(/"((?:\\.|[^"\\])*)"/).flatten.map do |literal|
    eval(%Q{"#{literal}"}) # rubocop:disable Security/Eval
  end.join
end

def check_binding_policy_source(relative_path)
  binding_source = source(relative_path)
  assert(
    binding_source.include?(
      'if (mkxp_net::certifiedOfflineNetworkPolicyActive())'
    ),
    "#{relative_path}: Ruby boundary must use the latched native policy"
  )
  assert(
    binding_source.include?('mkxp_net::refreshNetworkPolicyFromEnvironment();'),
    "#{relative_path}: host policy is not latched before Ruby runs"
  )
  assert(
    !binding_source.include?('mkxp_fs::fileExists("stdlib/net/http.rb")'),
    "#{relative_path}: policy must not depend on an optional stdlib file"
  )
  ruby_source = embedded_offline_ruby(binding_source)
  assert(ruby_source.include?('RPGMRCertifiedOfflineNetwork'),
         "#{relative_path}: embedded Ruby boundary is incomplete")
  %w[fiddle dl ffi].each do |feature|
    assert(ruby_source.include?(feature),
           "#{relative_path}: #{feature} native bridge is not blocked")
  end
  assert(ruby_source.include?("['system', 'exec', 'spawn', 'fork', 'syscall', '`']"),
         "#{relative_path}: subprocess escape routes are not blocked")
end

def check_native_ffi_policy
  relative_path = 'ThirdParty/mkxp-z/binding/miniffi-binding.cpp'
  ffi_source = source(relative_path)
  guard = ffi_source.index('mkxp_net::certifiedOfflineNetworkPolicyActive()')
  loader = ffi_source.index('SDL_LoadObject', guard || 0)
  assert(guard && loader && guard < loader,
         "#{relative_path}: certified-offline guard must precede native library loading")
  assert(ffi_source.include?('Native FFI disabled by certified offline host policy'),
         "#{relative_path}: native FFI denial is not explicit")
  puts "PASS #{relative_path} native FFI fail-closed contract"
end

def run_ruby_with(interpreter, label, body, stdin: false)
  arguments = stdin ? [interpreter] : [interpreter, '-e', body]
  options = { chdir: ROOT }
  options[:stdin_data] = body if stdin
  stdout, stderr, status = Open3.capture3(*arguments, **options)
  unless status.success?
    warn stdout
    warn stderr
    raise "#{label} failed"
  end
  puts "PASS #{label}"
end

def run_ruby(label, body)
  run_ruby_with(RbConfig.ruby, label, body)
end

def check_classic_ruby_boundaries(binding_paths)
  interpreters = Dir.glob(File.join(
    Dir.home,
    'Library/Caches/RPGMakerRunner/mkxp-z/{ruby18,ruby19,ruby30}/workspace/macos/Dependencies/build-macosx-arm64/bin/ruby'
  )).select { |path| File.executable?(path) }.sort

  if interpreters.empty?
    puts 'SKIP classic Ruby boundary execution (no cached helper Rubies)'
    return
  end

  compatibility_probe = <<~'RUBY'
    begin; system('true'); raise 'system escaped'; rescue IOError; end
    begin; Process.spawn('true'); raise 'spawn escaped'; rescue IOError; end
    begin; syscall(97, 2, 1, 0); raise 'syscall escaped'; rescue IOError; end
    begin; IO.popen('true'); raise 'popen escaped'; rescue IOError; end
    begin; Kernel.send('`'.to_sym, 'true'); raise 'backticks escaped'; rescue IOError; end
    begin; open('|true'); raise 'open pipe escaped'; rescue IOError; end
    raise 'Fiddle escaped' unless require('fiddle') == false
    raise 'guarded require alias escaped' unless send(:__rpgmr_network_policy_require, '/tmp/socket.bundle') == false
    begin; Net::HTTP.start('127.0.0.1', 80); raise 'Net::HTTP escaped'; rescue IOError; end
    raise 'Net::HTTP request classes missing' unless Net::HTTP::Get.new('/')
  RUBY
  game_net_http_probe = <<~'RUBY'
    module Net
      module HTTP
        GET = 'GET'
      end
    end
    raise 'game Net::HTTP module was replaced' if Net::HTTP.is_a?(Class) || Net::HTTP::GET != 'GET'
  RUBY

  interpreters.each do |interpreter|
    version, = Open3.capture2(interpreter, '-e', 'print RUBY_VERSION')
    binding_paths.each do |relative_path|
      body = embedded_offline_ruby(source(relative_path)) + compatibility_probe
      run_ruby_with(
        interpreter,
        "#{relative_path} Ruby #{version} boundary",
        body,
        stdin: true
      )
      run_ruby_with(
        interpreter,
        "#{relative_path} Ruby #{version} game Net::HTTP module",
        embedded_offline_ruby(source(relative_path)) + game_net_http_probe,
        stdin: true
      )
    end
  end
end

def check_win32_bridge(relative_path, mobile:)
  wrapper = File.join(ROOT, relative_path)
  stubs = <<~'RUBY'
    module Graphics
      def self.update; end
      def self.fullscreen; false; end
      def self.fullscreen=(_value); end
    end
    module Input
      def self.raw_key_states; {}; end
      def self.press?(_key); false; end
      def self.engine_update; end
    end
    module System
      def self.is_windows?; false; end
      def self.puts(*_args); end
    end
    module MKXP
      def self.puts(*_args); end
    end
    class Win32API
      @@native_inits = 0
      def initialize(*_args); @@native_inits += 1; end
      def call(*_args); 77; end
      def self.native_inits; @@native_inits; end
    end
  RUBY

  offline = stubs + <<~RUBY
    ENV['RPGMR_NETWORK_POLICY'] = 'certified_offline'
    load #{wrapper.inspect}
    raise 'native networking bridge reached' unless Win32API.native_inits == 0
    ENV.delete('RPGMR_NETWORK_POLICY')
    raise 'socket did not fail closed' unless Win32API.new('ws2_32.dll', 'socket').call == -1
    raise 'absolute DLL path escaped policy' unless Win32API.new('C:\\Windows\\System32\\ws2_32.dll', 'socket').call == -1
    raise 'legacy startup became fatal' unless Win32API.new('ws2_32', 'WSAStartup').call == 0
    raise 'getaddrinfo reported false success' unless Win32API.new('ws2_32', 'getaddrinfo').call != 0
  RUBY
  run_ruby("#{relative_path} offline Win32 bridge", offline)

  non_offline_assertion = if mobile
                            <<~'RUBY'
                              raise 'non-offline call was policy-intercepted' if instance.instance_variable_defined?(:@mkxp_wrap_impl)
                              raise 'mobile fallback behavior changed' unless instance.call == 0
                            RUBY
                          else
                            <<~'RUBY'
                              raise 'native non-offline path changed' unless Win32API.native_inits == 1
                              raise 'native non-offline result changed' unless instance.call == 77
                            RUBY
                          end
  non_offline = stubs + <<~RUBY
    ENV.delete('RPGMR_NETWORK_POLICY')
    load #{wrapper.inspect}
    instance = Win32API.new('ws2_32.dll', 'socket')
    #{non_offline_assertion}
    thread_api = Win32API.new('kernel32', 'GetCurrentThreadId', '', 'l')
    raise 'extensionless kernel32 shim failed' unless thread_api.call == 1
    mixed_case_thread_api = Win32API.new('Kernel32.dll', 'GetCurrentThreadId', '', 'l')
    raise 'mixed-case kernel32 shim received a collision suffix' unless mixed_case_thread_api.call == 1
    power_status = "\\0" * 12
    power_api = Win32API.new('kernel32.dll', 'GetSystemPowerStatus', 'p', 'i')
    raise 'power status shim reported failure' unless power_api.call(power_status) == 1
    expected_power_status = [1, 128, 255, 0, 0xFFFFFFFF, 0xFFFFFFFF]
    raise 'power status shim returned malformed data' unless power_status.unpack('CCCCVV') == expected_power_status
  RUBY
  run_ruby("#{relative_path} non-offline path", non_offline)
end

# Game-online sessions: WinINet and urlmon run over HTTPLite; Winsock stays
# closed. The probe drives the calls the way the games' own helpers do.
def check_game_online_win32_bridge(relative_path)
  wrapper = File.join(ROOT, relative_path)
  Dir.mktmpdir('rpgmr-win32-online.') do |directory|
    target = File.join(directory, 'gift.tmp')
    run_ruby("#{relative_path} game-online Win32 network", <<~RUBY)
      module Graphics
        def self.update; end
        def self.fullscreen; false; end
        def self.fullscreen=(_value); end
      end
      module Input
        def self.raw_key_states; {}; end
        def self.press?(_key); false; end
        def self.engine_update; end
      end
      module System
        def self.is_windows?; false; end
        def self.puts(*_args); end
      end
      module MKXP
        def self.puts(*_args); end
      end
      class Win32API
        def initialize(*_args); end
        def call(*_args); 77; end
      end
      module FGplayNetwork
        def self.policy; 'game_online'; end
      end
      module HTTPLite
        @requests = []
        class << self
          attr_reader :requests
          def get(url, headers = {}, redirect = false)
            @requests << [:get, url, headers, redirect]
            body = url.include?('missing') ? 'nope' : 'gift-data'
            { :status => url.include?('missing') ? 404 : 200, :body => body,
              :headers => { 'Content-Type' => 'text/plain' } }
          end
          def post_body(url, body, type, headers = {})
            @requests << [:post, url, body, type, headers]
            { :status => 201, :body => 'posted', :headers => {} }
          end
        end
      end
      ENV['RPGMR_NETWORK_POLICY'] = 'certified_offline'
      load #{wrapper.inspect}

      # A WinINet helper (Edicion Sombria's Net::HTTP): port 80, plain http.
      open_api = Win32API.new('wininet', 'InternetOpenA', 'plppl', 'l')
      connect_api = Win32API.new('wininet', 'InternetConnectA', 'lplpplll', 'l')
      request_api = Win32API.new('wininet', 'HttpOpenRequestA', 'lpppppll', 'l')
      header_api = Win32API.new('wininet', 'HttpAddRequestHeadersA', 'lpll', 'l')
      send_api = Win32API.new('wininet', 'HttpSendRequestA', 'lplpl', 'i')
      query_api = Win32API.new('wininet', 'HttpQueryInfoA', 'llppp', 'i')
      read_api = Win32API.new('wininet', 'InternetReadFile', 'lpip', 'l')
      close_api = Win32API.new('wininet', 'InternetCloseHandle', 'l', 'l')
      session = open_api.call('', 1, nil, nil, 0)
      raise 'InternetOpenA failed' if session == 0
      connection = connect_api.call(session, 'raw.githubusercontent.com', 80, nil, nil, 3, 0, 0)
      request = request_api.call(connection, 'GET', 'owner/repo/main/gift.txt', nil, nil, nil, 0, 0)
      raise 'HttpOpenRequestA failed' if connection == 0 || request == 0
      raise 'header not stored' unless header_api.call(request, 'User-Agent: RPG Maker XP', -1, 0x80000000) == 1
      raise 'HttpSendRequestA failed' unless send_api.call(request, nil, 0, '', 0) == 1
      method, url, headers, redirect = HTTPLite.requests.last
      raise "wrong request \#{url}" unless method == :get && url == 'http://raw.githubusercontent.com/owner/repo/main/gift.txt'
      raise 'redirects not followed' unless redirect == true && headers['User-Agent'] == 'RPG Maker XP'
      status = "\\0" * 1024
      raise 'status query failed' unless query_api.call(request, 19, status, [status.size - 1].pack('l'), nil) == 1
      raise 'wrong status' unless status.delete("\\0") == '200'
      raw = "\\0" * 1024
      query_api.call(request, 22, raw, [raw.size - 1].pack('l'), nil)
      raise 'raw headers missing' unless raw.delete("\\0").split("\\r\\n").include?('Content-Type: text/plain')
      content = ''
      loop do
        buffer = ' ' * 4
        count = [0].pack('i!')
        result = read_api.call(request, buffer, 4, count)
        read = count.unpack('i!')[0]
        break if result != 0 && read == 0
        content << buffer[0, read]
      end
      raise "wrong body \#{content.inspect}" unless content == 'gift-data'
      raise 'close failed' unless close_api.call(request) == 1 && close_api.call(request) == 0

      # A POST through WinINet keeps its body and content type.
      post = request_api.call(connection, 'POST', '/api', nil, nil, nil, 0x00800000, 0)
      header_api.call(post, 'Content-Type: application/x-www-form-urlencoded', -1, 0x80000000)
      raise 'POST failed' unless send_api.call(post, nil, 0, 'a=1', 3) == 1
      raise 'POST request wrong' unless HTTPLite.requests.last[0, 4] == [:post, 'https://raw.githubusercontent.com/api', 'a=1', 'application/x-www-form-urlencoded']

      # urlmon (Nervion's mystery gift): https download to a file.
      download = Win32API.new('urlmon', 'URLDownloadToFileA', 'lppll', 'l')
      raise 'download failed' unless download.call(0, 'https://example.org/gift', #{target.inspect}, 0, 0) == 0
      raise 'download not written' unless File.read(#{target.inspect}) == 'gift-data'
      raise 'missing file reported success' unless download.call(0, 'https://example.org/missing', #{target.inspect}, 0, 0) != 0
      raise 'cache entry delete failed' unless Win32API.new('wininet', 'DeleteUrlCacheEntryA', 'p', 'i').call('x') == 1

      # Winsock calls without an emulation stay closed: no false success.
      raise 'bind did not fail closed' unless Win32API.new('ws2_32', 'bind', 'ppl', 'l').call(0, '', 0) == -1
      raise 'getaddrinfo reported false success' unless Win32API.new('ws2_32', 'getaddrinfo', 'pppp', 'l').call('a', nil, nil, nil) != 0
      raise 'UDP socket created' unless Win32API.new('wsock32', 'socket', 'lll', 'l').call(2, 2, 17) == -1
    RUBY
  end
end

# Game-online Winsock against a real TCP peer, driven the way the games'
# socket scripts drive it (hostent read back through RtlMoveMemory, packed
# sockaddr_in and fd_set, 'p' buffers filled in place). The peer lives in
# this process; the probe runs in each Ruby the engine embeds, which have no
# socket extension, and gets already-connected descriptors through its fake
# FGplayNetwork.tcp_connect.
WINSOCK_CHILD_FD = 10

def serve_winsock_peer(peer)
  line = nil
  while (line = peer.gets)
    case line
    when /\A<CON\|/ then peer.write("<PNG>\n<CON result=2>\n")
    when /\APEEK/ then peer.write("peek-data\n")
    when /\ASLOW/
      sleep 0.7
      peer.write("late\n")
    when /\AGET /
      nil while (header = peer.gets) && header.strip != ''
      body = 'gift-data'
      peer.write("HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: #{body.size}\r\n\r\n#{body}")
      break
    when /\A<DSC>/ then break
    end
  end
  # The client shut its side down: say so before closing.
  peer.write("eof-seen\n") if line.nil?
rescue IOError, SystemCallError
  nil
ensure
  peer.close unless peer.closed?
end

def run_ruby_with_sockets(interpreter, label, body, sockets)
  options = { chdir: ROOT }
  sockets.each_with_index { |socket, index| options[WINSOCK_CHILD_FD + index] = socket }
  Open3.popen3(interpreter, options) do |stdin, stdout, stderr, wait|
    # Only the child keeps the descriptors, so its close reaches the peer.
    sockets.each(&:close)
    output = Thread.new { stdout.read }
    errors = Thread.new { stderr.read }
    stdin.write(body)
    stdin.close
    unless wait.join(60)
      Process.kill('KILL', wait.pid)
      warn errors.value
      raise "#{label} timed out"
    end
    status = wait.value
    unless status.success?
      warn output.value
      warn errors.value
      raise "#{label} failed"
    end
  end
  puts "PASS #{label}"
end

WINSOCK_PROBE = <<~'RUBY'
  # The engine's Ruby 1.8 has String#setbyte, without encodings.
  unless ''.respond_to?(:setbyte)
    class String
      def setbyte(index, byte)
        self[index] = byte.chr
        byte
      end
    end
  end
  module Graphics
    @frames = 0
    def self.update; @frames += 1; end
    def self.frames; @frames; end
    def self.fullscreen; false; end
    def self.fullscreen=(_value); end
  end
  module Input
    def self.raw_key_states; {}; end
    def self.press?(_key); false; end
    def self.engine_update; end
  end
  module System
    def self.is_windows?; false; end
    def self.puts(*_args); end
  end
  module MKXP
    def self.puts(*_args); end
  end
  class Win32API
    def initialize(*_args); end
    def call(*_args); 77; end
  end
  module FGplayNetwork
    @descriptors = DESCRIPTORS.dup
    @calls = []
    class << self
      attr_reader :calls
      def policy; 'game_online'; end
      def tcp_connect(host, port, timeout = nil)
        @calls << [host, port]
        raise Errno::ECONNREFUSED, "#{host}:#{port}" if host == 'refused.example'
        @descriptors.shift
      end
    end
  end
  ENV['RPGMR_NETWORK_POLICY'] = 'certified_offline'
  load WRAPPER

  def check(condition, message)
    raise message unless condition
  end

  def api(name, import)
    Win32API.new('ws2_32', name, import, 'l')
  end

  RTL = Win32API.new('kernel32', 'RtlMoveMemory', 'ppl', '')
  def ref(pointer, length)
    buffer = "\0" * length
    RTL.call(buffer, pointer, length)
    buffer
  end

  def last_error
    api('WSAGetLastError', '').call
  end

  # The games turn WSAGetLastError into an exception this way.
  def error_class(code)
    Errno.const_get(Errno.constants.detect { |c| Errno.const_get(c).new.errno == code })
  end

  socket_api = api('socket', 'lll')
  connect_api = api('connect', 'ppl')
  send_api = api('send', 'ppll')
  recv_api = api('recv', 'ppll')
  select_api = api('select', 'lpppp')
  close_api = api('closesocket', 'p')
  ioctl_api = api('ioctlsocket', 'plp')
  option_api = api('setsockopt', 'pllpl')
  shutdown_api = api('shutdown', 'pl')
  lookup_api = api('gethostbyname', 'p')

  data = "\0" * 400
  check(api('WSAStartup', 'lp').call(0x0202, data) == 0, 'WSAStartup failed')
  check(data[0, 2].unpack('v')[0] == 0x0202, 'WSADATA version missing')
  check(api('htons', 'l').call(6422) == 0x1619, 'htons wrong')
  check(api('htonl', 'l').call(0x01020304) == 0x04030201, 'htonl wrong')
  check(api('inet_addr', 'p').call('1.2.3.4') == 0x04030201, 'inet_addr wrong')
  check(api('inet_addr', 'p').call('not an address') == -1, 'inet_addr accepted a name')
  check(Win32API.new('ws2_32', 'inet_ntoa', 'l', 'p').call(api('inet_addr', 'p').call('5.135.154.100')) == '5.135.154.100',
        'inet_ntoa wrong')

  # gethostbyname on an IPv4 literal, read back as a 32-bit hostent.
  pointer = lookup_api.call('127.0.0.1')
  check(pointer != 0, 'gethostbyname failed')
  host = ref(pointer, 16).unpack('LLssL')
  check(ref(host[0], 256).unpack('c*').pack('c*').split("\0")[0] == '127.0.0.1', 'h_name wrong')
  check(host[2] == 2 && host[3] == 4, 'h_addrtype/h_length wrong')
  address = ref(ref(host[4], 4).unpack('L')[0], 4)
  check(address == [127, 0, 0, 1].pack('C4'), 'h_addr_list wrong')

  # One connection used like a login protocol (one message per line).
  s = socket_api.call(2, 1, 6)
  check(s > 0, 'socket failed')
  sockaddr = [2, PORT].pack('sn') + address + [].pack('x8')
  check(connect_api.call(s, sockaddr, sockaddr.size) == 0, 'connect failed')
  check(FGplayNetwork.calls.last == ['127.0.0.1', PORT], 'wrong destination')
  check(connect_api.call(s, sockaddr, sockaddr.size) == -1, 'second connect accepted')
  message = "<CON|version=1.2.7>\n"
  check(send_api.call(s, message, message.size, 0) == message.size, 'send failed')
  received = ''
  deadline = Time.now + 5
  until received.include?("<CON result=2>\n")
    check(Time.now < deadline, 'no reply')
    next if select_api.call(1, [1, s].pack('ll'), 0, 0, [0, 0].pack('ll')).zero?
    buffer = "\0" * 0xFFFF
    count = recv_api.call(s, buffer, 0xFFFF, 0)
    check(count > 0, 'recv failed')
    received << buffer[0, count]
  end
  check(received == "<PNG>\n<CON result=2>\n", "wrong reply #{received.inspect}")
  check(select_api.call(1, [1, s].pack('ll'), 0, 0, [0, 0].pack('ll')) == 0, 'idle socket reported ready')
  check(Graphics.frames == 0, 'frames presented while polling')

  # FIONREAD, MSG_PEEK and the ready set written back.
  send_api.call(s, "PEEK\n", 5, 0)
  idle = socket_api.call(2, 1, 6)
  set = [2, idle, s].pack('VVV')
  check(select_api.call(2, set, 0, 0, [2, 0].pack('ll')) == 1, 'select missed data')
  check(set.unpack('VV') == [1, s], 'ready set not written back')
  check(close_api.call(idle) == 0, 'closing an unconnected socket failed')
  waiting = [0].pack('L')
  check(ioctl_api.call(s, 0x4004667F, waiting) == 0 && waiting.unpack('L')[0] == 10, 'FIONREAD wrong')
  peek = "\0" * 4
  check(recv_api.call(s, peek, 4, 2) == 4 && peek == 'peek', 'MSG_PEEK wrong')
  rest = "\0" * 64
  check(recv_api.call(s, rest, 64, 0) == 10 && rest[0, 10] == "peek-data\n", 'data after peek wrong')

  # Non-blocking: nothing to read is WSAEWOULDBLOCK.
  check(ioctl_api.call(s, 0x8004667E, [1].pack('L')) == 0, 'FIONBIO failed')
  check(recv_api.call(s, "\0" * 8, 8, 0) == -1, 'non-blocking recv did not fail')
  check(error_class(last_error).new.errno == Errno::EWOULDBLOCK::Errno, 'not WSAEWOULDBLOCK')
  check(ioctl_api.call(s, 0x8004667E, [0].pack('L')) == 0, 'FIONBIO off failed')

  # Blocking recv waits for late data and keeps frames coming.
  send_api.call(s, "SLOW\n", 5, 0)
  late = "\0" * 16
  check(recv_api.call(s, late, 16, 0) == 5 && late[0, 5] == "late\n", 'blocking recv wrong')
  check(Graphics.frames > 0, 'no frame while waiting')

  # SO_RCVTIMEO bounds a blocking recv.
  check(option_api.call(s, 0xFFFF, 0x1006, [200].pack('L'), 4) == 0, 'setsockopt failed')
  started = Time.now
  check(recv_api.call(s, "\0" * 8, 8, 0) == -1, 'timed recv did not fail')
  check(Time.now - started < 2, 'receive timeout ignored')
  check(error_class(last_error) == Errno::ETIMEDOUT, 'not WSAETIMEDOUT')
  check(send_api.call(s, "<DSC>\n", 6, 0) == 6, 'goodbye not sent')
  check(close_api.call(s) == 0, 'closesocket failed')
  check(close_api.call(s) == -1 && error_class(last_error) == Errno::ENOTSOCK, 'closed handle accepted')
  check(recv_api.call(s, "\0" * 8, 8, 0) == -1, 'recv on a closed handle')

  # Plain HTTP the way the sockets scripts' downloader does it: a host name
  # (resolved when connecting), select(0.05) and recv(1) per byte.
  pointer = lookup_api.call('Gifts.Example')
  host = ref(pointer, 16).unpack('iissi')
  check(ref(host[0], 64).split("\0")[0] == 'Gifts.Example', 'h_name of a host name wrong')
  address = ref(ref(host[4], 4).unpack('l')[0], 4)
  check(address.unpack('C2') == [198, 18], 'stand-in address outside 198.18.0.0/15')
  check(lookup_api.call('gifts.example') == pointer, 'hostent buffer not reused')
  check(ref(ref(ref(pointer, 16).unpack('iissi')[4], 4).unpack('l')[0], 4) == address, 'same name, new address')
  http = socket_api.call(2, 1, 6)
  sockaddr = [2, 80].pack('sn') + address + [].pack('x8')
  check(connect_api.call(http, sockaddr, sockaddr.size) == 0, 'connect by name failed')
  check(FGplayNetwork.calls.last == ['gifts.example', 80], "name not passed on #{FGplayNetwork.calls.last.inspect}")
  request = "GET /gift HTTP/1.1\nHost: gifts.example\nProxy-Connection: Close\n\n"
  check(send_api.call(http, request, request.size, 0) == request.size, 'request not sent')
  read_line = lambda do
    line = ''
    loop do
      next if select_api.call(1, [1, http].pack('ll'), 0, 0, [0, 50_000].pack('ll')).zero?
      byte = "\0"
      check(recv_api.call(http, byte, 1, 0) == 1, 'recv(1) failed')
      break if byte == "\n"
      line << byte
    end
    line.sub(/\r\z/, '')
  end
  check(read_line.call == 'HTTP/1.1 200 OK', 'status line wrong')
  headers = {}
  while (line = read_line.call) != ''
    key, value = line.split(': ', 2)
    headers[key] = value
  end
  body = "\0" * headers['Content-Length'].to_i
  check(recv_api.call(http, body, body.size, 0) == 9 && body == 'gift-data', 'body wrong')
  check(select_api.call(1, [1, http].pack('ll'), 0, 0, [5, 0].pack('ll')) == 1, 'closed peer not readable')
  check(recv_api.call(http, "\0" * 8, 8, 0) == 0, 'recv after the peer closed is not 0')
  close_api.call(http)

  # shutdown(SD_SEND) reaches the peer, which still answers (Ruby 1.8 has
  # no half-close); SD_BOTH ends the connection on every Ruby.
  third = socket_api.call(2, 1, 6)
  sockaddr = [2, PORT].pack('sn') + [127, 0, 0, 1].pack('C4') + [].pack('x8')
  check(connect_api.call(third, sockaddr, sockaddr.size) == 0, 'third connect failed')
  check(shutdown_api.call(third, 1) == 0, 'shutdown(SD_SEND) failed')
  if RUBY_VERSION >= '1.9'
    answer = "\0" * 32
    check(recv_api.call(third, answer, 32, 0) == 9 && answer[0, 9] == "eof-seen\n", 'peer did not see the shutdown')
  end
  check(shutdown_api.call(third, 2) == 0, 'shutdown(SD_BOTH) failed')
  check(select_api.call(1, [1, third].pack('ll'), 0, 0, [0, 0].pack('ll')) == 1, 'shut socket not readable')
  check(recv_api.call(third, "\0" * 8, 8, 0) == 0, 'recv after SD_BOTH is not 0')
  check(send_api.call(third, 'x', 1, 0) == -1 && error_class(last_error) == Errno::ESHUTDOWN, 'send after SD_BOTH')
  check(close_api.call(third) == 0, 'closing a shut socket failed')

  # A refused connection raises the matching Errno through the game's check.
  refused = socket_api.call(2, 1, 6)
  check(lookup_api.call('refused.example') != 0, 'lookup failed')
  address = ref(ref(ref(lookup_api.call('refused.example'), 16).unpack('LLssL')[4], 4).unpack('L')[0], 4)
  sockaddr = [2, 6422].pack('sn') + address + [].pack('x8')
  check(connect_api.call(refused, sockaddr, sockaddr.size) == -1, 'refused connect succeeded')
  check(error_class(last_error) == Errno::ECONNREFUSED, 'not WSAECONNREFUSED')
  check(send_api.call(refused, 'x', 1, 0) == -1 && error_class(last_error) == Errno::ENOTCONN, 'send before connect')
  close_api.call(refused)
  check(lookup_api.call('bad name!') == 0, 'invalid name resolved')
  check(api('WSACleanup', '').call == 0, 'WSACleanup failed')
RUBY

def check_game_online_winsock(relative_path)
  wrapper = File.join(ROOT, relative_path)
  server = TCPServer.new('127.0.0.1', 0)
  port = server.addr[1]
  [RbConfig.ruby, *classic_rubies].each do |interpreter|
    version, = Open3.capture2(interpreter, '-e', 'print RUBY_VERSION')
    clients = Array.new(3) { TCPSocket.new('127.0.0.1', port) }
    peers = Array.new(3) { Thread.new(server.accept) { |peer| serve_winsock_peer(peer) } }
    header = "WRAPPER = #{wrapper.inspect}\nPORT = #{port}\n" \
             "DESCRIPTORS = #{(0...clients.size).map { |index| WINSOCK_CHILD_FD + index }.inspect}\n"
    run_ruby_with_sockets(interpreter, "#{relative_path} Ruby #{version} game-online Winsock",
                          header + WINSOCK_PROBE, clients)
    peers.each { |peer| peer.join(5) }
  end
ensure
  server&.close
end

# Game-online sessions keep PokeUpdater from handing over to a desktop
# updater: the new version is reported, nothing is launched.
def check_game_online_poke_updater
  stubs = File.join(ROOT, 'ThirdParty/mkxp-z-apple-mobile/scripts/postload/pokemon_online_stubs.rb')
  run_ruby('pokemon_online_stubs game-online PokeUpdater guard', <<~RUBY)
    class PokemonSystem; end
    module FGplayNetworkShim
      def self.online?; true; end
    end
    module PokeUpdater
      @calls = []
      class << self; attr_reader :calls; end
      module_function
      def validate_version(url, from_update_button = false, update = true)
        PokeUpdater.calls << [url, from_update_button, update]
        IO.popen('updater.exe') if update
        raise IOError, 'Not available on this device (IO.popen)' if url == 'forced'
        :reported
      end
      def check_for_updates
        validate_version('https://pastebin.com/raw/x')
      end
    end
    load #{stubs.inspect}
    raise 'update still launched' unless PokeUpdater.check_for_updates == :reported
    raise 'arguments changed' unless PokeUpdater.calls == [['https://pastebin.com/raw/x', false, false]]
    raise 'forced update not contained' unless PokeUpdater.validate_version('forced', true).nil?
    load #{stubs.inspect}
    PokeUpdater.validate_version('again', true)
    raise 'guard installed twice' unless PokeUpdater.calls.last == ['again', true, false]
  RUBY
  run_ruby('pokemon_online_stubs offline PokeUpdater untouched', <<~RUBY)
    class PokemonSystem; end
    module PokeUpdater
      module_function
      def validate_version(url, from_update_button = false, update = true); update; end
    end
    load #{stubs.inspect}
    raise 'offline updater changed' unless PokeUpdater.validate_version('u') == true
  RUBY
end

def check_native_http(relative_path)
  net_source = source(relative_path)
  assert(net_source.include?('std::strcmp(policy, "certified_offline") == 0'),
         "#{relative_path}: missing exact policy check")
  assert(net_source.include?('std::atomic<bool> sCertifiedOfflineNetworkPolicy(false)'),
         "#{relative_path}: host policy is not held outside mutable Ruby ENV")
  [
    'HTTPLite request construction',
    'HTTPLite GET',
    'HTTPLite POST',
    'HTTPLite POST body',
  ].each do |operation|
    assert(net_source.include?("enforceNetworkAccessAllowed(\"#{operation}\")"),
           "#{relative_path}: missing guard for #{operation}")
  end
  guard = net_source.index('enforceNetworkAccessAllowed("HTTPLite GET")')
  parser = net_source.index('auto target = readURL(destination.c_str());', guard)
  assert(guard && parser && guard < parser,
         "#{relative_path}: GET guard must run before URL parsing/network setup")
  puts "PASS #{relative_path} native HTTP fail-closed contract"
end

def check_native_http_behavior(source_root)
  absolute_root = File.join(ROOT, source_root)
  harness = <<~'CPP'
    #include "net/net.h"
    #include "util/exception.h"
    #include <cstdlib>
    #include <string>

    int main() {
      setenv("RPGMR_NETWORK_POLICY", "certified_offline", 1);
      mkxp_net::refreshNetworkPolicyFromEnvironment();
      unsetenv("RPGMR_NETWORK_POLICY");
      if (!mkxp_net::certifiedOfflineNetworkPolicyActive()) return 10;

      try {
        mkxp_net::HTTPRequest request("http://127.0.0.1:9/");
        (void)request;
        return 11;
      } catch (const Exception &error) {
        if (error.msg.find("certified offline host policy") == std::string::npos) return 12;
      }

      setenv("RPGMR_NETWORK_POLICY", "system_default", 1);
      mkxp_net::refreshNetworkPolicyFromEnvironment();
      if (mkxp_net::certifiedOfflineNetworkPolicyActive()) return 13;
      return 0;
    }
  CPP

  run_native_net_harness(source_root, harness)
  puts "PASS #{source_root} native policy latch and denial behavior"
end

# Compiles +harness+ (C++ on stdin) with the engine's net sources and runs it.
def run_native_net_harness(source_root, harness)
  absolute_root = File.join(ROOT, source_root)
  apple_transport = File.join(absolute_root, 'src/net/net-apple.mm')
  Dir.mktmpdir('rpgmr-network-policy.') do |directory|
    executable = File.join(directory, 'native-policy-test')
    command = [
      'clang++', '-std=c++14', '-pthread',
      "-I#{File.join(absolute_root, 'src')}",
      "-I#{File.join(absolute_root, 'src/net')}",
      '-x', 'c++', '-',
      File.join(absolute_root, 'src/net/net.cpp'),
      File.join(absolute_root, 'src/net/LUrlParser.cpp'),
    ]
    if File.exist?(apple_transport)
      command += ['-x', 'objective-c++', apple_transport, '-framework', 'Foundation']
    end
    command += ['-o', executable]
    stdout, stderr, status = Open3.capture3(*command, stdin_data: harness)
    unless status.success?
      warn stdout
      warn stderr
      raise "#{source_root}: native policy harness did not compile"
    end
    stdout, stderr, status = Open3.capture3(executable)
    unless status.success?
      raise "#{source_root}: native policy harness failed " \
            "(exit #{status.exitstatus}): #{stdout}#{stderr}"
    end
  end
end

# Game-online sessions: nothing leaves the device until the player answers,
# http redirects are followed and TCP connects.
def check_native_game_online_behavior(source_root)
  harness = <<~'CPP'
    #include "net/net.h"
    #include "util/exception.h"
    #include "httplib.h"
    #include <atomic>
    #include <cerrno>
    #include <cstdlib>
    #include <string>
    #include <thread>
    #include <unistd.h>

    static std::atomic<int> asked(0);
    static bool allow(const char *) { ++asked; return true; }
    static bool refuse(const char *) { ++asked; return false; }

    static int refusedHTTP(const std::string &url) {
      try {
        mkxp_net::HTTPRequest request(url.c_str());
        (void)request.get();
        return 1;
      } catch (const Exception &error) {
        return error.msg.find("not allowed by the player") == std::string::npos ? 2 : 0;
      }
    }

    int main() {
      setenv("RPGMR_NETWORK_POLICY", "game_online", 1);
      mkxp_net::refreshNetworkPolicyFromEnvironment();
      unsetenv("RPGMR_NETWORK_POLICY");
      if (!mkxp_net::gameOnlineNetworkPolicyActive()) return 20;
      if (mkxp_net::certifiedOfflineNetworkPolicyActive()) return 21;

      httplib::Server server;
      server.Get("/old", [](const httplib::Request &, httplib::Response &response) {
        response.set_redirect("/new");
      });
      server.Get("/new", [](const httplib::Request &, httplib::Response &response) {
        response.set_content("online", "text/plain");
      });
      const int port = server.bind_to_any_port("127.0.0.1");
      if (port <= 0) return 22;
      std::thread thread([&server] { server.listen_after_bind(); });
      while (!server.is_running()) usleep(1000);
      const std::string base = "http://127.0.0.1:" + std::to_string(port);

      int result = 0;
      mkxp_net::NetworkError error;
      do {
        // Nobody to ask: nothing is sent.
        mkxp_net::setConsentProvider(nullptr);
        if (refusedHTTP(base + "/new")) { result = 23; break; }
        if (mkxp_net::openTCPConnection("127.0.0.1", port, 2, error) >= 0 ||
            error.kind != mkxp_net::NetworkError::Refused || error.code != EACCES) { result = 24; break; }

        // The player says no.
        mkxp_net::setConsentProvider(refuse);
        if (refusedHTTP(base + "/new") || asked != 1) { result = 25; break; }
        if (mkxp_net::openTCPConnection("127.0.0.1", port, 2, error) >= 0 ||
            error.kind != mkxp_net::NetworkError::Refused || asked != 2) { result = 26; break; }

        // The player says yes: redirects are followed unless the game opts out.
        mkxp_net::setConsentProvider(allow);
        mkxp_net::HTTPRequest following((base + "/old").c_str());
        mkxp_net::HTTPResponse moved = following.get();
        if (moved.status() != 200 || moved.body() != "online") { result = 27; break; }
        mkxp_net::HTTPRequest staying((base + "/old").c_str(), false);
        mkxp_net::HTTPResponse redirect = staying.get();
        if (redirect.status() != 302 || redirect.headers()["Location"] != "/new") { result = 28; break; }

        const int fd = mkxp_net::openTCPConnection("127.0.0.1", port, 2, error);
        if (fd < 0 || error.kind != mkxp_net::NetworkError::None) { result = 29; break; }
        close(fd);
        if (mkxp_net::openTCPConnection("127.0.0.1", 9, 2, error) >= 0 ||
            error.kind != mkxp_net::NetworkError::System) { result = 30; break; }
        if (mkxp_net::openTCPConnection("", 80, 2, error) >= 0 ||
            error.kind != mkxp_net::NetworkError::Resolve) { result = 31; break; }
      } while (false);
      server.stop();
      thread.join();
      if (result) return result;

      // Certified offline refuses TCP before asking anyone.
      setenv("RPGMR_NETWORK_POLICY", "certified_offline", 1);
      mkxp_net::refreshNetworkPolicyFromEnvironment();
      const int before = asked;
      if (mkxp_net::openTCPConnection("127.0.0.1", 9, 2, error) >= 0 ||
          error.kind != mkxp_net::NetworkError::Refused || asked != before) return 32;
      if (mkxp_net::gameOnlineNetworkPolicyActive()) return 33;
      return 0;
    }
  CPP
  run_native_net_harness(source_root, harness)
  puts "PASS #{source_root} game-online consent, redirects and TCP"
end

# The Ruby surface a game-online session installs: subprocesses and native
# libraries stay closed, networking does not.
def embedded_game_online_ruby(binding_source)
  body = binding_source[
    /mkxp_net::gameOnlineNetworkPolicyActive\(\)\) \{.*?rb_eval_string\((.*?)\n\s*\);/m,
    1
  ]
  raise 'game-online Ruby surface not found' unless body

  body.scan(/"((?:\\.|[^"\\])*)"/).flatten.map do |literal|
    eval(%Q{"#{literal}"}) # rubocop:disable Security/Eval
  end.join
end

GAME_ONLINE_PROBE = <<~'RUBY'
  raise 'network was denied' if defined?(RPGMRCertifiedOfflineNetwork)
  begin; system('true'); raise 'system escaped'; rescue IOError; end
  begin; Process.spawn('true'); raise 'spawn escaped'; rescue IOError; end
  begin; IO.popen('true'); raise 'popen escaped'; rescue IOError; end
  begin; open('|true'); raise 'open pipe escaped'; rescue IOError; end
  raise 'Fiddle escaped' unless require('fiddle') == false
  raise 'guarded require alias escaped' unless send(:__rpgmr_network_policy_require, '/tmp/dl.bundle') == false
  module Net
    module HTTP
      GET = 'GET'
    end
  end
  raise 'game Net::HTTP module was replaced' if Net::HTTP.is_a?(Class) || Net::HTTP::GET != 'GET'
RUBY

def check_game_online_boundary(relative_path)
  ruby_source = embedded_game_online_ruby(source(relative_path))
  run_ruby("#{relative_path} game-online boundary", ruby_source + GAME_ONLINE_PROBE + <<~'RUBY')
    require 'socket'
    server = TCPServer.new('127.0.0.1', 0)
    client = TCPSocket.new('127.0.0.1', server.addr[1])
    client.close
    server.close
  RUBY
  classic_rubies.each do |interpreter|
    version, = Open3.capture2(interpreter, '-e', 'print RUBY_VERSION')
    run_ruby_with(interpreter, "#{relative_path} Ruby #{version} game-online boundary",
                  ruby_source + GAME_ONLINE_PROBE, stdin: true)
  end
end

# On the Mac a game that asks for another program gets no answer, not an error
# that stops its scripts: a text reader that looks for VoiceOver with backticks.
def check_mac_commands_answer_nothing
  boundary = source('ThirdParty/mkxp-z/binding/binding-mri.cpp')
  compat = File.read(File.join(ROOT, 'ThirdParty/mkxp-z/scripts/preload/fgplay_network_compat.rb'))
  Dir.mktmpdir do |folder|
    marker = File.join(folder, 'ran')
    probe = <<~RUBY
      command = #{"touch #{marker}".inspect}
      raise 'a blocked command stops the game' unless system(command).nil? && spawn(command).nil?
      raise 'backticks stop the game' unless `\#{command}` == '' && Kernel.send('`'.to_sym, command) == ''
      begin; IO.popen(command); raise 'popen escaped'; rescue IOError; end
      raise 'a command ran' if File.exist?(#{marker.inspect})
    RUBY
    { 'offline' => embedded_offline_ruby(boundary), 'game-online' => embedded_game_online_ruby(boundary) }.each do |policy, ruby_source|
      run_ruby("Mac #{policy} commands answer nothing", ruby_source + compat + probe)
      classic_rubies.each do |interpreter|
        version, = Open3.capture2(interpreter, '-e', 'print RUBY_VERSION')
        run_ruby_with(interpreter, "Mac Ruby #{version} #{policy} commands answer nothing",
                      ruby_source + compat + probe, stdin: true)
      end
    end
  end
end

def classic_rubies
  Dir.glob(File.join(
    Dir.home,
    'Library/Caches/RPGMakerRunner/mkxp-z/{ruby18,ruby19,ruby30}/workspace/macos/Dependencies/build-macosx-arm64/bin/ruby'
  )).select { |path| File.executable?(path) }.sort
end

def check_mobile_http_wrapper
  wrapper = File.join(
    ROOT,
    'ThirdParty/mkxp-z-apple-mobile/scripts/preload/http_compat.rb'
  )
  fake_native = <<~'RUBY'
    module HTTPLite
      @native_calls = 0
      class << self
        attr_reader :native_calls
        def get(*_args); @native_calls += 1; { :status => 200, :body => 'online', :headers => {} }; end
        def post(*_args); @native_calls += 1; { :status => 200, :body => 'online', :headers => {} }; end
        def post_body(*_args); @native_calls += 1; { :status => 200, :body => 'online', :headers => {} }; end
      end
    end
  RUBY

  run_ruby('mobile HTTP wrapper offline behavior', fake_native + <<~RUBY)
    ENV['RPGMR_NETWORK_POLICY'] = 'certified_offline'
    load #{wrapper.inspect}
    raise 'HTTPLite native method reached' unless HTTP.get('http://127.0.0.1') == '' && HTTPLite.native_calls == 0
    raise 'download reported false success' unless HTTP.download('http://127.0.0.1', '/', '/tmp/blocked') == 0
  RUBY

  run_ruby('mobile HTTP wrapper non-offline behavior', fake_native + <<~RUBY)
    ENV.delete('RPGMR_NETWORK_POLICY')
    load #{wrapper.inspect}
    raise 'non-offline HTTPLite path changed' unless HTTP.get('http://127.0.0.1') == 'online' && HTTPLite.native_calls == 1
    raise 'non-offline download compatibility changed' unless HTTP.download('http://127.0.0.1', '/', '/tmp/unused') == 200
    raise 'socket provided outside game-online sessions' if FGplayNetworkShim.provide_socket
  RUBY

  # The native policy wins over a guest ENV that claims otherwise.
  fake_policy = <<~'RUBY'
    module FGplayNetwork
      def self.policy; 'game_online'; end
    end
  RUBY
  Dir.mktmpdir('rpgmr-http-download.') do |directory|
    game = File.join(directory, 'game')
    Dir.mkdir(game)
    run_ruby('mobile HTTP wrapper game-online download', fake_native + fake_policy + <<~RUBY)
      ENV['RPGMR_NETWORK_POLICY'] = 'certified_offline'
      Dir.chdir(#{game.inspect})
      load #{wrapper.inspect}
      raise 'game-online session treated as offline' if FGplayNetworkShim.offline? || !FGplayNetworkShim.online?
      progress = []
      status = HTTP.download('http://127.0.0.1', '/news.txt', 'news.txt', proc { |done, total| progress << [done, total] })
      raise 'download status changed' unless status == 200 && HTTPLite.native_calls == 1
      raise 'download not written' unless File.read('news.txt') == 'online'
      raise 'download progress missing' unless progress == [[6, 6]]
      raise 'download outside the game' unless HTTP.download('http://127.0.0.1', '/news.txt', '../news.txt') == 0
      raise 'written outside the game' if File.exist?('../news.txt') || HTTPLite.native_calls != 1
      raise 'socket provided without a native connector' if FGplayNetworkShim.provide_socket
    RUBY
  end

  # `require 'socket'` classes over a real TCP descriptor. The test process
  # connects with its own socket library, then hides those classes so the
  # shim defines its own around the descriptor.
  run_ruby('mobile HTTP wrapper game-online TCPSocket', fake_native + <<~RUBY)
    require 'socket'
    server = TCPServer.new('127.0.0.1', 0)
    native = TCPSocket.new('127.0.0.1', server.addr[1])
    native.autoclose = false
    peer = server.accept
    $native_fd = native.fileno
    $connected = []
    %i[TCPServer TCPSocket IPSocket BasicSocket Socket SocketError].each do |name|
      Object.send(:remove_const, name)
    end
    module FGplayNetwork
      def self.policy; 'game_online'; end
      def self.tcp_connect(host, port, timeout = nil)
        $connected << [host, port]
        $native_fd
      end
    end
    load #{wrapper.inspect}
    raise 'socket not provided' unless FGplayNetworkShim.provide_socket
    raise 'TCPSocket is not an IO' unless TCPSocket < IPSocket && IPSocket < BasicSocket && BasicSocket < IO
    raise 'SocketError missing' unless SocketError < StandardError
    raise 'Socket constants missing' unless Socket::IPPROTO_TCP == 6 && Socket::TCP_NODELAY == 1
    socket = TCPSocket.open('example.org', 'http')
    raise 'port not resolved' unless $connected == [['example.org', 80]]
    raise 'peer address wrong' unless socket.peeraddr[1] == 80 && socket.peeraddr[2] == 'example.org'
    socket.write_nonblock("hello\\n")
    raise 'peer did not receive' unless peer.gets == "hello\\n"
    raise 'Object#send broken' unless socket.send(:class) == TCPSocket
    socket.send('again', 0)
    raise 'BasicSocket#send did not write' unless peer.read(5) == 'again'
    peer.write('pong')
    peer.flush
    raise 'select failed' unless IO.select([socket], nil, nil, 1)
    raise 'nread wrong' unless socket.nread == 4 && socket.ready?
    raise 'recv wrong' unless socket.recv(4096) == 'pong'
    peer.close
    raise 'recv after close is not empty' unless socket.recv(4096) == ''
    socket.close
    raise 'second provide failed' unless FGplayNetworkShim.provide_socket
    begin
      FGplayNetworkShim.port_number('no-such-service')
      raise 'unknown service accepted'
    rescue SocketError
    end
    server.close
  RUBY
end

check_native_http('ThirdParty/mkxp-z/src/net/net.cpp')
check_native_http('ThirdParty/mkxp-z-apple-mobile/src/net/net.cpp')
check_native_http_behavior('ThirdParty/mkxp-z')
check_native_http_behavior('ThirdParty/mkxp-z-apple-mobile')
check_native_game_online_behavior('ThirdParty/mkxp-z-apple-mobile')
check_native_ffi_policy

# Each eval mutates global Ruby networking classes, so isolate the two bindings.
binding_paths = [
  'ThirdParty/mkxp-z/binding/binding-mri.cpp',
  'ThirdParty/mkxp-z-apple-mobile/binding/binding-mri.cpp',
]
binding_paths.each do |relative_path|
  check_binding_policy_source(relative_path)
  run_ruby("#{relative_path} install without socket preload", <<~RUBY)
    ROOT = #{ROOT.inspect} unless defined?(ROOT)
    binding_source = File.read(File.join(ROOT, #{relative_path.inspect}))
    body = binding_source[/mkxp_net::refreshNetworkPolicyFromEnvironment\\(\\);.*?rb_eval_string\\((.*?)\\n\\s*\\);/m, 1]
    raise 'certified-offline Ruby surface not found' unless body
    ruby_source = body.scan(/\"((?:\\\\.|[^\"\\\\])*)\"/).flatten.map { |literal| eval(%Q{\"\#{literal}\"}) }.join
    eval(ruby_source, TOPLEVEL_BINDING, #{relative_path.inspect})
    raise 'boundary did not install' unless defined?(RPGMRCertifiedOfflineNetwork)
    module Net
      module HTTP
        GET = 'GET'
      end
    end
    raise 'game Net::HTTP module was replaced' if Net::HTTP.is_a?(Class)
  RUBY
  run_ruby("#{relative_path} Ruby loopback boundary", <<~RUBY)
    require 'socket'
    require 'open3'
    require 'pty'
    ROOT = #{ROOT.inspect} unless defined?(ROOT)
    binding_source = File.read(File.join(ROOT, #{relative_path.inspect}))
    body = binding_source[/mkxp_net::refreshNetworkPolicyFromEnvironment\\(\\);.*?rb_eval_string\\((.*?)\\n\\s*\\);/m, 1]
    raise 'certified-offline Ruby surface not found' unless body
    ruby_source = body.scan(/\"((?:\\\\.|[^\"\\\\])*)\"/).flatten.map { |literal| eval(%Q{\"\#{literal}\"}) }.join
    server = TCPServer.new('127.0.0.1', 0)
    port = server.addr[1]
    eval(ruby_source, TOPLEVEL_BINDING, #{relative_path.inspect})
    begin
      TCPSocket.new('127.0.0.1', port)
      raise 'loopback socket escaped certified-offline boundary'
    rescue IOError => error
      raise unless error.message.include?('certified offline host policy')
    end
    begin
      Net::HTTP.start('127.0.0.1', port)
      raise 'Net::HTTP escaped certified-offline boundary'
    rescue IOError
    end
    raise 'socket require was not blocked' unless require('socket') == false
    raise 'absolute socket extension require was not blocked' unless require('/tmp/socket.bundle') == false
    begin
      load('/tmp/net/http.rb')
      raise 'absolute Net::HTTP load escaped certified-offline boundary'
    rescue IOError
    end
    raise 'Fiddle require was not blocked' unless require('fiddle') == false
    raise 'DL extension require was not blocked' unless require('/tmp/dl.bundle') == false
    raise 'Open3 require was not blocked' unless require('open3') == false
    raise 'PTY require was not blocked' unless require('pty') == false
    raise 'guarded require alias escaped policy' unless send(:__rpgmr_network_policy_require, '/tmp/socket.bundle') == false
    begin
      send(:__rpgmr_network_policy_load, '/tmp/net/http.rb')
      raise 'guarded load alias escaped policy'
    rescue IOError
    end
    begin
      system(#{RbConfig.ruby.inspect}, '-e', 'exit 0')
      raise 'Kernel.system escaped certified-offline boundary'
    rescue IOError
    end
    begin
      Process.spawn(#{RbConfig.ruby.inspect}, '-e', 'exit 0')
      raise 'Process.spawn escaped certified-offline boundary'
    rescue IOError
    end
    begin
      syscall(97, 2, 1, 0)
      raise 'Kernel.syscall escaped certified-offline boundary'
    rescue IOError
    end
    begin
      IO.popen([#{RbConfig.ruby.inspect}, '-e', 'exit 0']) { |_io| }
      raise 'IO.popen escaped certified-offline boundary'
    rescue IOError
    end
    begin
      Kernel.send(:\`, 'true')
      raise 'backticks escaped certified-offline boundary'
    rescue IOError
    end
    begin
      open('|true') { |_io| }
      raise 'Kernel.open pipe escaped certified-offline boundary'
    rescue IOError
    end
    begin
      Open3.popen3('true') { |_stdin, _stdout, _stderr, _wait| }
      raise 'preloaded Open3 escaped certified-offline boundary'
    rescue IOError
    end
    begin
      PTY.spawn('true') { |_stdout, _stdin, _pid| }
      raise 'preloaded PTY escaped certified-offline boundary'
    rescue IOError
    end
    server.close
  RUBY
end
check_classic_ruby_boundaries(binding_paths)
check_game_online_boundary('ThirdParty/mkxp-z-apple-mobile/binding/binding-mri.cpp')
check_game_online_boundary('ThirdParty/mkxp-z/binding/binding-mri.cpp')
check_mac_commands_answer_nothing

check_win32_bridge('ThirdParty/mkxp-z/scripts/preload/win32_wrap.rb', mobile: false)
check_win32_bridge(
  'ThirdParty/mkxp-z-apple-mobile/scripts/preload/win32_wrap.rb',
  mobile: true
)
check_game_online_win32_bridge('ThirdParty/mkxp-z-apple-mobile/scripts/preload/win32_wrap.rb')
check_game_online_winsock('ThirdParty/mkxp-z-apple-mobile/scripts/preload/win32_wrap.rb')
check_game_online_win32_bridge('ThirdParty/mkxp-z/scripts/preload/win32_wrap.rb')
check_game_online_winsock('ThirdParty/mkxp-z/scripts/preload/win32_wrap.rb')
check_game_online_poke_updater
check_mobile_http_wrapper

puts 'Certified-offline and game-online network policy checks passed.'
