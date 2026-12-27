# http_compat.rb
#
# Network calls that never take the game down (preload, every profile and
# every Ruby: 1.8.7, 1.9.3 and 3.1).
#
# 1. HTTPLite.get / post / post_body (binding/http-binding.cpp) are wrapped:
#    - under the host's certified-offline policy they answer an empty
#      response ({:status => 0, :body => "", :headers => {}}) without
#      touching the native client;
#    - otherwise they pass their arguments through unchanged, and a
#      StandardError or MKXPError from the native side becomes that same
#      empty response plus a log line. MKXPError derives from Exception, so
#      Essentials' own `HTTPLite.get(url) rescue ""` would not catch it.
#    Anything else (Interrupt, SystemExit, Reset/RGSSReset, ScriptError,
#    NoMemoryError, ...) is left to propagate.
#    HTTPLite.download(url, path, on_progress, headers) is added here: games
#    that update themselves fetch their patch with it. It writes only inside
#    the game's folder or its saves, up to DOWNLOAD_LIMIT, and +path+ appears
#    once the file is complete.
# 2. The HTTP module (HTTP.get, HTTP.post, HTTP.download) that some fan
#    games call. get/post always answer a String. download: offline it
#    answers 0; in a game-online session it downloads to +path+ and answers
#    the HTTP status; otherwise it reports full progress once and answers
#    200, so "is there an update?" probes see a harmless result.
# 3. Game-online sessions (the player may let the game use the internet):
#    `require 'socket'` defines TCPSocket, its parents and Socket over
#    FGplayNetwork.tcp_connect, the engine having no socket extension. The
#    first connection, HTTP or TCP, asks the player (native). Nothing is
#    defined in other sessions, and nothing when the game already has a
#    TCPSocket: Essentials forks that ship their own Winsock "Sockets"
#    script keep their own class hierarchy.
#
# The policy is read once, the first time this file loads: the engine's
# FGplayNetwork.policy (latched natively before any game script), else the
# RPGMRCertifiedOfflineNetwork module or ENV['RPGMR_NETWORK_POLICY']. Games
# may write to ENV later; that does not change anything. The real barrier is
# native (net.cpp); this wrapper is the second line.
#
# No threads, retries or timers are added here. Log lines go to MKXP.puts
# when that exists.

unless Object.const_defined?(:FGplayNetworkShim)
  module FGplayNetworkShim
    # "certified_offline", "game_online", "default" or nil (older engine).
    def self.native_policy
      return nil unless Object.const_defined?(:FGplayNetwork)
      network = Object.const_get(:FGplayNetwork)
      network.respond_to?(:policy) ? network.policy.to_s : nil
    rescue StandardError
      nil
    end

    @policy = native_policy
    @offline = @policy == 'certified_offline' ||
               (@policy.nil? &&
                (Object.const_defined?(:RPGMRCertifiedOfflineNetwork) ||
                 ENV['RPGMR_NETWORK_POLICY'] == 'certified_offline'))
    @online = !@offline && @policy == 'game_online'
    @offline_reported = false

    def self.offline?
      @offline ? true : false
    end

    def self.online?
      @online ? true : false
    end

    def self.say(text)
      return unless Object.const_defined?(:MKXP)
      log = Object.const_get(:MKXP)
      log.puts("[http_compat] network: #{text}") if log.respond_to?(:puts)
    rescue StandardError
      nil
    end

    # The answer for "no network": a new Hash every time, so callers may
    # modify it freely.
    def self.empty_response
      { :status => 0, :body => '', :headers => {} }
    end

    # Errors from the native client that are turned into empty_response.
    def self.recoverable_errors
      errors = [StandardError]
      if Object.const_defined?(:MKXPError)
        native = Object.const_get(:MKXPError)
        errors << native if native.is_a?(Module)
      end
      errors
    end

    # Body of every wrapped HTTPLite call. +verb+ only labels the log line.
    def self.native_request(verb)
      if offline?
        unless @offline_reported
          @offline_reported = true
          say('offline host policy: HTTP requests answer status 0 without ' \
              'contacting the network')
        end
        return empty_response
      end
      begin
        yield
      rescue *recoverable_errors => error
        say("#{verb} failed (#{error.class}: #{error.message}); answering status 0")
        empty_response
      end
    end

    # The native module, or a NameError when the engine has none. Checked by
    # name so the engine's unknown-constant hook never hands back a stub.
    def self.lite
      unless Object.const_defined?(:HTTPLite)
        raise NameError, 'HTTPLite is not available in this engine'
      end
      Object.const_get(:HTTPLite)
    end

    # Joins an HTTP call's host and query (both converted with to_s):
    # empty query -> host; host ending in "/", or query starting with "/" or
    # "?" -> plain concatenation; otherwise host + "/" + query. A host with a
    # trailing slash and a query with a leading one keep both slashes.
    def self.join(host, query)
      head = host.to_s
      tail = query.to_s
      return head if tail.empty?
      if head.end_with?('/') || tail.start_with?('/') || tail.start_with?('?')
        head + tail
      else
        head + '/' + tail
      end
    end

    # The text an HTTP module call answers for an HTTPLite response. The
    # HTTP status is not looked at.
    def self.body_text(response)
      if response.is_a?(Hash)
        body = response[:body]
        body.is_a?(String) ? body : body.to_s
      else
        response.to_s
      end
    end

    # HTTP.get / HTTP.post: the yielded block performs the HTTPLite call.
    def self.text_request(verb, host, query)
      url = join(host, query)
      body_text(yield(url))
    rescue StandardError => error
      say("#{verb} #{url} failed (#{error.class}: #{error.message})")
      ''
    end

    # HTTP.download outside game-online sessions: nothing is fetched and
    # +path+ is never written.
    def self.pretend_download(host, query, on_progress)
      return 0 if offline?
      join(host, query) # same argument conversion as get/post
      report_progress(on_progress, 100, 100)
      200
    rescue StandardError => error
      say("DOWNLOAD failed (#{error.class}: #{error.message})")
      0
    end

    # HTTP.download in a game-online session: +path+ is written only when
    # the server answers 200. Answers the HTTP status (0 without one).
    def self.download(host, query, path, on_progress)
      url = join(host, query)
      lite.download(url, path, on_progress)[:status].to_i
    rescue StandardError => error
      say("DOWNLOAD #{url} failed (#{error.class}: #{error.message})")
      0
    end

    # What one request of a download asks for: the game can move its progress
    # bar in between, and no request has to last as long as the whole file.
    DOWNLOAD_PIECE = 1024 * 1024

    # Largest file a game may download.
    DOWNLOAD_LIMIT = 512 * 1024 * 1024

    # Room to ask for a zip, in times its size: real updates grow up to five
    # times when unpacked, over the zips that came before.
    UNPACKED = 8

    # Where the game runs; it may change folder later.
    GAME_FOLDER = Dir.pwd

    # Body of HTTPLite.download. Answers the server's response, without its
    # body. The file gets its name when it is complete: until then, and if it
    # fails, whatever was at +path+ stays as it was.
    def self.fetch_file(url, path, on_progress, headers)
      path = download_target(path)
      unfinished = path + '.part'
      asked = { 'Accept-Encoding' => 'identity' }
      asked = headers.merge(asked) if headers.is_a?(Hash)
      file = nil
      done = 0
      total = nil
      until total && done >= total
        piece = asked.merge('Range' => "bytes=#{done}-#{done + DOWNLOAD_PIECE - 1}")
        response = lite.get(url, piece)
        body = response[:body].to_s
        case response[:status]
        when 206
          range = response_header(response, 'Content-Range').to_s
          unless range =~ %r{\Abytes (\d+)-(\d+)/(\d+)\z} && $1.to_i == done && !body.empty? &&
                 body.bytesize == $2.to_i - done + 1
            raise IOError, "piece #{range.inspect} instead of byte #{done}"
          end
          total = $3.to_i
          # From here on, only pieces of this same version of the file.
          version = response_header(response, 'ETag').to_s
          version = response_header(response, 'Last-Modified').to_s if version !~ /\A"/
          asked['If-Range'] = version unless version.empty?
        when 200
          # The whole file: this server sends no pieces, or it has a new one.
          file.close if file
          file = nil
          done = 0
          total = body.bytesize
        else
          return response.merge(:body => '')
        end
        raise IOError, "#{total} bytes, more than a game may download" if total > DOWNLOAD_LIMIT
        if file.nil?
          check_room(unfinished, path =~ /\.zip\z/i ? UNPACKED * total : total)
          file = File.open(unfinished, 'wb')
        end
        file.write(body)
        done += body.bytesize
        report_progress(on_progress, done, total) if total > 0
      end
      file.close
      File.rename(unfinished, path)
      response.merge(:status => 200, :body => '')
    ensure
      if file
        file.close unless file.closed?
        File.delete(unfinished) if File.exist?(unfinished)
      end
    end

    # Raises Errno::ENOSPC unless the disk has that much room: an update that
    # runs out of disk while unpacking leaves the game without some of its files.
    def self.check_room(path, bytes)
      File.open(path, 'wb') do |file|
        # F_PREALLOCATE: all of it or nothing, from the end of the file.
        file.fcntl(42, [4, 3, 0, bytes, 0].pack('LLqqq'))
      end
    rescue Errno::ENOSPC
      raise
    rescue SystemCallError, NotImplementedError
      nil # a disk that cannot reserve room says so when it is full
    ensure
      File.delete(path) if File.exist?(path)
    end

    # +path+ if it is inside the game's folder or its saves, without following
    # links. It stays as the game wrote it: File sends "Save Data/" to the saves.
    def self.download_target(path)
      name = path.to_s.tr('\\', '/')
      target = File.expand_path(name)
      folders = [GAME_FOLDER]
      if Object.const_defined?(:System) && System.respond_to?(:data_directory)
        folders << File.expand_path(System.data_directory.to_s)
      end
      folder = folders.find { |root| target.start_with?(root + '/') }
      raise IOError, "#{path.inspect} is not a file of this game" if folder.nil? || File.directory?(target)
      step = folder
      target[(folder.length + 1)..-1].split('/').each do |part|
        step = File.join(step, part)
        raise IOError, "#{path.inspect} goes through a link" if File.symlink?(step)
      end
      name
    end

    # Servers and clients write header names with different capitals.
    def self.response_header(response, name)
      found = response[:headers].find { |key, value| key.to_s.casecmp(name) == 0 }
      found && found[1]
    end

    def self.report_progress(on_progress, done, total)
      if on_progress.respond_to?(:call)
        on_progress.call(done, total)
      elsif on_progress.is_a?(String) && HTTP.respond_to?(on_progress, true)
        # A method name, e.g. one of the game's top-level methods.
        HTTP.send(on_progress, done, total)
      end
    end

    # --- require 'socket' -----------------------------------------------------
    # Called by the require fallback (platform_compat.rb) when the engine has
    # no socket extension. Answers true when the classes are there.
    def self.provide_socket
      return false unless online?
      return true if @socket_provided
      unless Object.const_defined?(:TCPSocket)
        unless Object.const_defined?(:FGplayNetwork) &&
               Object.const_get(:FGplayNetwork).respond_to?(:tcp_connect)
          return false
        end
        install_socket_classes
        say('TCPSocket provided for the game; the player is asked before connecting')
      end
      @socket_provided = true
    rescue StandardError => error
      say("socket classes not installed (#{error.class}: #{error.message})")
      false
    end

    # A port number or a common service name.
    def self.port_number(port)
      return port.to_i if port.is_a?(Integer)
      text = port.to_s
      return text.to_i if text =~ /\A\d+\z/
      services = { 'http' => 80, 'https' => 443, 'ftp' => 21 }
      return services[text.downcase] if services.key?(text.downcase)
      raise SocketError, "no such service #{text}"
    end

    # FIONREAD on Darwin.
    BYTES_READABLE = 0x4004667f
    MSG_PEEK = 2

    def self.install_socket_classes
      unless Object.const_defined?(:SocketError)
        Object.const_set(:SocketError, Class.new(StandardError))
      end

      basic = Class.new(IO) do
        # "" once the peer has closed the connection, like a socket.
        def recv(length, flags = 0)
          received(readpartial(length), length, flags)
        rescue EOFError
          ''
        end

        def recv_nonblock(length, flags = 0)
          received(read_nonblock(length), length, flags)
        end

        # Peeked bytes go back to the front of this IO, so that every way of
        # reading it (IO.select included) still finds them. The next read gets
        # them first, completed with what has arrived since.
        def received(data, length, flags)
          missing = length - data.size
          data << readpartial(missing) if missing > 0 && arrived > 0
          unless (flags.to_i & FGplayNetworkShim::MSG_PEEK).zero?
            put_back(data)
            @fgplay_peeked = true
          end
          data
        end
        private :received

        def put_back(data)
          if respond_to?(:ungetbyte)
            ungetbyte(data)
          else
            data.unpack('C*').reverse.each { |byte| ungetc(byte) }
          end
        end
        private :put_back

        # BasicSocket#send(mesg, flags); any other call is Object#send.
        def send(*args, &block)
          if args.size >= 2 && args[0].is_a?(String) && args[1].is_a?(Integer)
            write(args[0])
          else
            __send__(*args, &block)
          end
        end

        # Bytes waiting to be read (io/wait's nread).
        def nread
          return arrived unless @fgplay_peeked && IO.select([self], nil, nil, 0)
          data = readpartial(65_536)
          put_back(data)
          data.size + arrived
        rescue EOFError
          0
        end

        # The same, without the bytes that were put back.
        def arrived
          buffer = [0].pack('l')
          ioctl(FGplayNetworkShim::BYTES_READABLE, buffer)
          buffer.unpack('l').first
        end
        private :arrived

        def ready?
          nread > 0
        end

        # Socket options are the system's defaults.
        def setsockopt(*args); 0; end
        def getsockopt(*args); nil; end
        def shutdown(*args); 0; end
      end
      Object.const_set(:BasicSocket, basic)

      ip = Class.new(basic) do
        def peeraddr(*args)
          host, port = @fgplay_peer || ['', 0]
          ['AF_INET', port, host, host]
        end

        def addr(*args)
          ['AF_INET', 0, 'localhost', '127.0.0.1']
        end
      end
      Object.const_set(:IPSocket, ip)

      tcp = Class.new(ip) do
        class << self
          # TCPSocket.new / TCPSocket.open; with a block, yields and closes.
          def new(host, port, *ignored)
            port = FGplayNetworkShim.port_number(port)
            descriptor = FGplayNetwork.tcp_connect(host.to_s, port)
            socket = for_fd(descriptor, 'r+')
            socket.instance_variable_set(:@fgplay_peer, [host.to_s, port])
            socket.sync = true
            socket.binmode
            return socket unless block_given?
            begin
              yield socket
            ensure
              socket.close unless socket.closed?
            end
          end

          def open(*args, &block)
            new(*args, &block)
          end
        end
      end
      Object.const_set(:TCPSocket, tcp)

      unless Object.const_defined?(:Socket)
        socket = Class.new(basic) do
          class << self
            def tcp(host, port, *ignored, &block)
              TCPSocket.new(host, port, &block)
            end

            def gethostname
              'localhost'
            end
          end
        end
        { 'AF_INET' => 2, 'PF_INET' => 2, 'AF_INET6' => 30, 'PF_INET6' => 30,
          'AF_UNSPEC' => 0, 'SOCK_STREAM' => 1, 'SOCK_DGRAM' => 2,
          'IPPROTO_TCP' => 6, 'IPPROTO_UDP' => 17, 'SOL_SOCKET' => 0xffff,
          'SO_REUSEADDR' => 4, 'SO_KEEPALIVE' => 8, 'SO_LINGER' => 0x80,
          'SO_SNDBUF' => 0x1001, 'SO_RCVBUF' => 0x1002, 'TCP_NODELAY' => 1,
          'MSG_PEEK' => MSG_PEEK, 'SHUT_RD' => 0, 'SHUT_WR' => 1,
          'SHUT_RDWR' => 2 }.each do |name, value|
          socket.const_set(name, value)
        end
        Object.const_set(:Socket, socket)
      end
      true
    end

    # Removes a singleton method if +object+ has its own copy (a previous
    # load of this file), so redefining it prints no warning.
    def self.forget_singleton(object, name)
      meta = class << object; self; end
      meta.send(:remove_method, name)
    rescue NameError
      nil
    end
  end
end

# --- HTTPLite: wrap the three native requests, once, and add download --------
if Object.const_defined?(:HTTPLite)
  begin
    http_lite_singleton = class << HTTPLite; self; end
    [[:get, 'GET'], [:post, 'POST'], [:post_body, 'POST']].each do |name, verb|
      next unless http_lite_singleton.method_defined?(name)
      native_name = :"__fgplay_native_#{name}"
      next if http_lite_singleton.method_defined?(native_name) ||
              http_lite_singleton.private_method_defined?(native_name)
      http_lite_singleton.send(:alias_method, native_name, name)
      http_lite_singleton.send(:private, native_name)
      http_lite_singleton.send(:define_method, name) do |*args|
        FGplayNetworkShim.native_request(verb) { send(native_name, *args) }
      end
    end
    unless http_lite_singleton.method_defined?(:download)
      def HTTPLite.download(url, path, on_progress = nil, headers = nil)
        FGplayNetworkShim.native_request('DOWNLOAD') do
          FGplayNetworkShim.fetch_file(url, path, on_progress, headers)
        end
      end
    end
  rescue StandardError => error
    FGplayNetworkShim.say("HTTPLite wrapper not installed (#{error.class}: #{error.message})")
  end
end

# --- HTTP: the module fan games call -----------------------------------------
# Defined before any game script; a game that later defines its own
# HTTP.get/post/download simply replaces these.
if !Object.const_defined?(:HTTP) || Object.const_get(:HTTP).instance_of?(Module)
  module HTTP
    [:get, :post, :download].each do |name|
      FGplayNetworkShim.forget_singleton(self, name)
    end

    def self.get(host, query = '')
      FGplayNetworkShim.text_request('GET', host, query) do |url|
        FGplayNetworkShim.lite.get(url)
      end
    end

    # Form fields go to HTTPLite.post untouched (nil becomes {}).
    def self.post(host, query = '', body = {})
      fields = body.nil? ? {} : body
      FGplayNetworkShim.text_request('POST', host, query) do |url|
        FGplayNetworkShim.lite.post(url, fields)
      end
    end

    def self.download(host, query, path, on_progress = nil)
      if FGplayNetworkShim.online?
        FGplayNetworkShim.download(host, query, path, on_progress)
      else
        FGplayNetworkShim.pretend_download(host, query, on_progress)
      end
    end
  end
else
  FGplayNetworkShim.say('HTTP is already defined as a class; HTTP module not installed')
end
