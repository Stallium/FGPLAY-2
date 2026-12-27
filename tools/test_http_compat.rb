# Behaviour tests for scripts/preload/http_compat.rb
# Ruby 1.8.7 syntax on purpose: the same file runs on 1.8.7, 1.9.3 and 3.1.
#
# The offline decision is taken once per process, so each scenario runs in
# its own interpreter:
#   ruby test_http_compat.rb --list
#   ruby test_http_compat.rb SCENARIO [WORK_DIR]
# Scripts/ios-engine/test-compat-stubs.py runs every scenario on every Ruby.
# A stand-in HTTPLite counts calls and records arguments; MKXPError derives
# from Exception as in binding/binding-util.cpp.

ENGINE_ROOT = File.expand_path('..', File.dirname(__FILE__))
SCRIPT = File.join(ENGINE_ROOT, 'scripts', 'preload', 'http_compat.rb')

$scenarios = []
def scenario(name, &body)
  $scenarios << [name, body]
end

def check(condition, message)
  raise "FAIL: #{message}" unless condition
end

def raises?(klass)
  yield
  false
rescue klass
  true
end

class WarningSink
  attr_reader :text
  def initialize; @text = ''; end
  def write(*parts); parts.each { |part| @text << part.to_s }; 0; end
  def flush; self; end
end

def define(source)
  eval(source, TOPLEVEL_BINDING)
end

ENGINE = <<'RUBY'
class MKXPError < Exception; end
class Reset < Exception; end
module MKXP
  @log = []
  def self.puts(text); @log << text.to_s; end
  def self.log; @log; end
end
RUBY

# Native stand-in. `HTTPLite.answer` is what every call returns; set it to
# an exception class or instance to make the calls raise instead.
NATIVE = <<'RUBY'
module HTTPLite
  @calls = []
  @answer = { :status => 200, :body => 'online', :headers => {} }
  class << self
    attr_accessor :answer
    def calls; @calls; end
    def get(*args); respond_with(:get, args); end
    def post(*args); respond_with(:post, args); end
    def post_body(*args); respond_with(:post_body, args); end
    def respond_with(name, args)
      @calls << [name, args]
      raise @answer if @answer.is_a?(Exception) ||
                       (@answer.is_a?(Class) && @answer <= Exception)
      @answer
    end
  end
  module JSON
    def self.parse(text); [:parsed, text]; end
    def self.stringify(value); 'json'; end
  end
end
RUBY

# A server that keeps one file, for HTTPLite.download. +ranges+ off: it sends
# the whole file whatever is asked. +breaks_at+: byte from which every request
# fails. +replaced_at+: byte from which it has a newer file.
FILE_SERVER = <<'RUBY'
class << HTTPLite
  attr_accessor :content, :ranges, :breaks_at, :breaks_with, :replaced_at, :newer
  def get(url, headers = {}, *rest)
    @calls << [:get, [url, headers]]
    first, last = headers['Range'].to_s.scan(/\d+/).map { |text| text.to_i }
    first ||= 0
    if breaks_at && first >= breaks_at
      raise breaks_with if breaks_with.is_a?(Class)
      return { :status => breaks_with, :body => 'sorry', :headers => {} }
    end
    self.content = newer if replaced_at && first >= replaced_at
    tag = '"' + content.size.to_s + '"'
    if !ranges || (headers['If-Range'] && headers['If-Range'] != tag)
      return { :status => 200, :body => content.dup, :headers => { 'Etag' => tag } }
    end
    piece = content[first..last]
    { :status => 206, :body => piece,
      :headers => { 'etag' => tag,
                    'content-range' => "bytes #{first}-#{first + piece.size - 1}/#{content.size}" } }
  end
end
RUBY

# The game runs in WORK_DIR/game and saves in WORK_DIR/saves.
def file_server(size)
  work = ARGV[1]
  raise 'WORK_DIR required' unless work
  ['', 'game', 'saves', 'outside'].each do |name|
    folder = File.join(work, name)
    Dir.mkdir(folder) unless File.directory?(folder)
  end
  Dir.chdir(File.join(work, 'game'))
  define("module System; def self.data_directory; #{File.join(work, 'saves/').inspect}; end; end")
  setup(:server => FILE_SERVER)
  HTTPLite.ranges = true
  HTTPLite.content = (0...size / 4).map { |number| [number].pack('N') }.join
  File.join(Dir.pwd, 'patch.zip')
end

def on_disk(path)
  File.open(path, 'rb') { |file| file.read }
end

def offline_lines
  MKXP.log.select { |line| line.include?('offline') }
end

def empty_response?(value)
  value.is_a?(Hash) && value.keys.length == 3 && value[:status] == 0 &&
    value[:body] == '' && value[:headers] == {}
end

def setup(options)
  ENV.delete('RPGMR_NETWORK_POLICY')
  ENV['RPGMR_NETWORK_POLICY'] = options[:policy] if options[:policy]
  define(ENGINE) unless options[:no_engine]
  define(NATIVE) unless options[:no_native]
  define(options[:server]) if options[:server]
  define('module RPGMRCertifiedOfflineNetwork; end') if options[:offline_module]
  load SCRIPT
end

# --- offline (C-T1, C-T2, C-R3, C-R4) -------------------------------------------

def check_offline_behaviour
  check(HTTP.get('http://127.0.0.1') == '', 'HTTP.get offline')
  check(HTTP.post('http://127.0.0.1', 'x', { 'a' => '1' }) == '', 'HTTP.post offline')
  check(HTTP.download('http://127.0.0.1', '/', '/tmp/blocked') == 0, 'HTTP.download offline')
  called = false
  check(HTTP.download('h', 'q', '/tmp/x', lambda { |a, b| called = true }) == 0 && !called,
        'download callback ran offline')
  first = HTTPLite.get('http://x')
  second = HTTPLite.get('http://x')
  check(empty_response?(first) && !first.equal?(second), 'HTTPLite.get offline answer')
  check(empty_response?(HTTPLite.post('http://x', {})), 'HTTPLite.post offline answer')
  check(empty_response?(HTTPLite.post_body('http://x', 'b', 'text/plain')), 'post_body offline answer')
  check(HTTPLite.calls.empty?, "the native client was reached: #{HTTPLite.calls.inspect}")
  check(offline_lines.length == 1, "expected one offline line, got #{MKXP.log.inspect}")
end

scenario('offline_by_environment') do
  setup(:policy => 'certified_offline')
  check_offline_behaviour
end

scenario('offline_by_engine_module') do
  setup(:offline_module => true)
  check_offline_behaviour
end

scenario('offline_decided_once') do
  setup(:policy => 'certified_offline')
  ENV['RPGMR_NETWORK_POLICY'] = 'default'
  check(empty_response?(HTTPLite.get('http://x')) && HTTPLite.calls.empty?, 'ENV change reopened the network')
  load SCRIPT
  check(empty_response?(HTTPLite.get('http://x')) && HTTPLite.calls.empty?, 'reload changed the decision')
end

scenario('online_decided_once') do
  setup({})
  ENV['RPGMR_NETWORK_POLICY'] = 'certified_offline'
  check(HTTP.get('http://h') == 'online' && HTTPLite.calls.length == 1, 'ENV change closed the network')
end

scenario('other_policy_values_are_online') do
  setup(:policy => 'Certified_Offline')
  check(HTTP.get('http://h') == 'online', 'only the exact value means offline')
end

# --- online (C-T3, C-T10, C-R5) -----------------------------------------------------

scenario('online_passthrough') do
  setup({})
  check(HTTP.get('http://127.0.0.1') == 'online' && HTTPLite.calls.length == 1, 'HTTP.get online')
  check(HTTPLite.calls.last == [:get, ['http://127.0.0.1']], 'HTTP.get must pass only the URL')
  check(HTTP.download('http://127.0.0.1', '/', '/tmp/unused') == 200, 'download online')
  check(HTTPLite.calls.length == 1, 'download used the network')
  answer = { :status => 201, :body => 'raw', :headers => { 'A' => 'b' } }
  HTTPLite.answer = answer
  headers = { 'A' => 'b' }
  check(HTTPLite.get('u', headers, false).equal?(answer), 'HTTPLite.get result not passed through')
  check(HTTPLite.calls.last == [:get, ['u', headers, false]], 'HTTPLite.get arguments changed')
  check(HTTPLite.post('u', { 'k' => 'v' }).equal?(answer), 'post result')
  check(HTTPLite.post_body('u', 'body', 'text/plain', headers).equal?(answer), 'post_body result')
  check(HTTPLite.calls.last == [:post_body, ['u', 'body', 'text/plain', headers]], 'post_body arguments')
  check(MKXP.log.empty?, "online calls logged: #{MKXP.log.inspect}")
  check(HTTPLite::JSON.parse('x') == [:parsed, 'x'], 'HTTPLite::JSON touched')
end

# --- URL joining (C-T4, C-R10) ---------------------------------------------------------

scenario('url_joining') do
  setup({})
  [[['http://h', 'x/y'], 'http://h/x/y'],
   [['http://h/', 'x'], 'http://h/x'],
   [['http://h', '/x'], 'http://h/x'],
   [['http://h', '?q=1'], 'http://h?q=1'],
   [['http://h', ''], 'http://h'],
   [['http://h'], 'http://h'],
   [['http://h/', '/x'], 'http://h//x'],
   [[nil, nil], ''],
   [[:abc, 'p'], 'abc/p']].each do |args, url|
    HTTP.get(*args)
    check(HTTPLite.calls.last == [:get, [url]], "#{args.inspect} gave #{HTTPLite.calls.last.inspect}")
  end
end

# --- POST and response shapes (C-T5, C-T6, C-R8, C-R9) ------------------------------------

scenario('post_fields') do
  setup({})
  HTTP.post('http://h', 'p', nil)
  check(HTTPLite.calls.last == [:post, ['http://h/p', {}]], 'nil body')
  fields = { 'a' => '1' }
  HTTP.post('http://h', 'p', fields)
  check(HTTPLite.calls.last[1][1].equal?(fields), 'form fields copied or changed')
  HTTP.post('http://h', 'p')
  check(HTTPLite.calls.last == [:post, ['http://h/p', {}]], 'default body')
  symbols = { :a => 1 }
  HTTP.post('http://h', 'p', symbols)
  check(HTTPLite.calls.last[1][1].equal?(symbols), 'symbol keys must pass unchanged')
end

scenario('response_shapes') do
  setup({})
  HTTPLite.answer = { :status => 404, :body => 'nf', :headers => {} }
  check(HTTP.get('http://h') == 'nf', 'status must not be checked')
  HTTPLite.answer = { :status => 200, :body => nil, :headers => {} }
  check(HTTP.get('http://h') == '', 'nil body')
  HTTPLite.answer = 'raw'
  check(HTTP.get('http://h') == 'raw', 'non-Hash answer')
  HTTPLite.answer = nil
  check(HTTP.get('http://h') == '', 'nil answer')
  check(HTTP.post('http://h') == '', 'nil answer via post')
end

# --- errors (C-T7, C-T8, C-R6) -------------------------------------------------------------

scenario('errors_become_status_zero') do
  setup({})
  [RuntimeError.new('boom'), MKXPError.new('netfail'), ArgumentError.new('arity'),
   IOError.new('io'), TypeError.new('type')].each do |error|
    HTTPLite.answer = error
    MKXP.log.clear
    check(empty_response?(HTTPLite.get('u')), "get with #{error.class}")
    check(empty_response?(HTTPLite.post('u', {})), "post with #{error.class}")
    check(empty_response?(HTTPLite.post_body('u', 'b', 't')), "post_body with #{error.class}")
    check(MKXP.log.length == 3, "expected three log lines for #{error.class}: #{MKXP.log.inspect}")
    check(MKXP.log[0].include?('GET') && MKXP.log[0].include?(error.class.to_s), "GET line: #{MKXP.log[0]}")
    check(MKXP.log[1].include?('POST') && MKXP.log[2].include?('POST'), 'POST lines')
    check(HTTP.get('http://h') == '' && HTTP.post('http://h') == '', "HTTP with #{error.class}")
  end
end

scenario('other_exceptions_propagate') do
  setup({})
  other = Class.new(Exception)
  [Interrupt, SystemExit, Reset, other, NoMemoryError, ScriptError].each do |klass|
    HTTPLite.answer = klass
    [lambda { HTTPLite.get('u') }, lambda { HTTPLite.post('u', {}) },
     lambda { HTTPLite.post_body('u', 'b', 't') }, lambda { HTTP.get('http://h') },
     lambda { HTTP.post('http://h') }].each_with_index do |call, index|
      reached = nil
      begin
        call.call
      rescue Exception => error
        reached = error
      end
      check(reached.is_a?(klass), "#{klass} was swallowed (call #{index})")
    end
  end
end

# --- download (C-T9, C-R11) --------------------------------------------------------------

def progress_named(*args)
  $named_progress << args
end

scenario('download_callbacks') do
  setup({})
  seen = []
  check(HTTP.download('h', 'x', '/tmp/a', lambda { |done, total| seen << [done, total] }) == 200, 'proc')
  check(seen == [[100, 100]], "proc calls: #{seen.inspect}")
  $named_progress = []
  check(HTTP.download('h', 'x', '/tmp/a', 'progress_named') == 200, 'named callback')
  check($named_progress == [[100, 100]], "named calls: #{$named_progress.inspect}")
  $named_progress = []
  check(HTTP.download('h', 'x', '/tmp/a', nil) == 200, 'nil callback')
  check(HTTP.download('h', 'x', '/tmp/a', :progress_named) == 200, 'symbol callback')
  check(HTTP.download('h', 'x', '/tmp/a', 'no_such_progress') == 200, 'unknown name')
  check($named_progress.empty?, 'a symbol or unknown name was called')
  check(HTTP.download('h', 'x', '/tmp/a', lambda { |a, b| raise 'progress broke' }) == 0, 'raising callback')
  check(MKXP.log.any? { |line| line.include?('DOWNLOAD') }, 'download failure not logged')
  check(raises?(ArgumentError) { HTTP.download('h', 'x') }, 'two arguments must be refused')
  check(HTTPLite.calls.empty?, 'download reached the network')
end

scenario('download_writes_nothing') do
  work = ARGV[1]
  raise 'WORK_DIR required' unless work
  setup({})
  target = File.join(work, 'download.bin')
  HTTP.download('h', 'x', target)
  check(!File.exist?(target), 'download created a file')
end

# --- HTTPLite.download: the file itself, for games that update themselves -------

MEGABYTE = 1024 * 1024

scenario('file_download_in_pieces') do
  target = file_server(2 * MEGABYTE + 400_000)
  $named_progress = []
  answer = HTTPLite.download('https://h/patch.zip', target, 'progress_named', 'Authorization' => 'Basic x')
  check(answer[:status] == 200 && answer[:body] == '', "answer: #{answer.inspect[0, 200]}")
  check(on_disk(target) == HTTPLite.content, 'the file is not the one on the server')
  total = HTTPLite.content.size
  check($named_progress == [[MEGABYTE, total], [2 * MEGABYTE, total], [total, total]],
        "progress: #{$named_progress.inspect}")
  check(HTTPLite.calls.all? { |call| call[1][1]['Authorization'] == 'Basic x' }, "the game's headers were lost")
end

scenario('file_download_without_ranges') do
  target = file_server(MEGABYTE + 4)
  HTTPLite.ranges = false
  seen = []
  answer = HTTPLite.download('http://h/patch.zip', target, lambda { |done, total| seen << [done, total] })
  check(answer[:status] == 200 && on_disk(target) == HTTPLite.content, 'whole file')
  check(HTTPLite.calls.length == 1 && seen == [[MEGABYTE + 4, MEGABYTE + 4]], "progress: #{seen.inspect}")
end

scenario('file_download_of_a_file_replaced_meanwhile') do
  target = file_server(2 * MEGABYTE)
  HTTPLite.replaced_at = MEGABYTE
  HTTPLite.newer = 'new' * 400_000
  answer = HTTPLite.download('http://h/patch.zip', target)
  check(answer[:status] == 200 && on_disk(target) == 'new' * 400_000, 'two versions were mixed')
end

scenario('file_download_refused') do
  target = file_server(MEGABYTE)
  HTTPLite.breaks_at = 0
  HTTPLite.breaks_with = 401
  answer = HTTPLite.download('http://h/patch.zip', target)
  check(answer[:status] == 401, 'the game must see the status')
  check(!File.exist?(target), 'an error page was saved as the file')
end

scenario('file_download_cut_short') do
  target = file_server(3 * MEGABYTE)
  HTTPLite.breaks_at = MEGABYTE
  HTTPLite.breaks_with = MKXPError
  check(HTTPLite.download('http://h/patch.zip', target)[:status] == 0, 'status 0 without a connection')
  check(!File.exist?(target), 'half a file was left behind')
  HTTPLite.breaks_with = 503
  check(HTTPLite.download('http://h/patch.zip', target)[:status] == 503, 'the status that ended it')
  check(!File.exist?(target), 'half a file was left behind')
end

# What a failed download may leave in the folder: nothing new, nothing changed.
def left_behind(target)
  Dir.entries(File.dirname(target)).select { |name| name.start_with?(File.basename(target)) }.sort
end

scenario('file_download_keeps_the_old_file') do
  target = file_server(3 * MEGABYTE)
  File.open(target, 'wb') { |file| file.write('the version that works') }
  HTTPLite.breaks_at = MEGABYTE
  HTTPLite.breaks_with = MKXPError
  halfway = nil
  HTTPLite.download('http://h/patch.zip', target, lambda { |_done, _total| halfway = on_disk(target) })
  check(halfway == 'the version that works', 'the file had its name before it was complete')
  check(on_disk(target) == 'the version that works', 'a failed download took the old file with it')
  check(left_behind(target) == ['patch.zip'], "left behind: #{left_behind(target).inspect}")
  HTTPLite.breaks_at = nil
  check(HTTPLite.download('http://h/patch.zip', target)[:status] == 200, 'second try')
  check(on_disk(target) == HTTPLite.content && left_behind(target) == ['patch.zip'], 'complete file')
end

scenario('file_download_without_space') do
  target = file_server(2 * MEGABYTE)
  class << File
    alias_method :open_with_space, :open
    def open(*args, &block)
      file = open_with_space(*args, &block)
      if args[1] == 'wb' && !block
        def file.write(text)
          raise Errno::ENOSPC if pos > 0
          super
        end
      end
      file
    end
  end
  check(HTTPLite.download('http://h/patch.zip', target)[:status] == 0, 'a full disk is a failed download')
  check(HTTPLite.calls.length == 2 && left_behind(target).empty?, "left behind: #{left_behind(target).inspect}")
end

scenario('file_download_without_room_to_unpack') do
  target = file_server(2 * MEGABYTE)
  # Room for the file, not for what it brings: the game would replace only
  # some of its own files.
  class File
    def fcntl(command, request)
      bytes = request.unpack('LLqqq')[3]
      raise Errno::ENOSPC if command == 42 && bytes > 9 * 1024 * 1024
      0
    end
  end
  check(HTTPLite.download('http://h/patch.zip', target)[:status] == 0, 'the game would be left half updated')
  check(HTTPLite.calls.length == 1 && left_behind(target).empty?, "left behind: #{left_behind(target).inspect}")
  check(HTTPLite.download('http://h/song.ogg', 'song.ogg')[:status] == 200, 'there is nothing to unpack in this one')
  File.delete('song.ogg')
  HTTPLite.content = HTTPLite.content[0, MEGABYTE]
  File.open(target + '.part', 'wb') { |file| file.write('from an app that was closed' * 100_000) }
  check(HTTPLite.download('http://h/patch.zip', target)[:status] == 200, 'there is room for this one')
  check(on_disk(target) == HTTPLite.content && left_behind(target) == ['patch.zip'], 'complete file')
end

scenario('file_download_stays_in_the_game') do
  file_server(12)
  outside = File.expand_path('../outside')
  saves = System.data_directory
  File.symlink(outside, 'link') unless File.symlink?('link')
  File.symlink(File.join(outside, 'b.zip'), 'link.zip') unless File.symlink?('link.zip')
  Dir.mkdir('sub') unless File.directory?('sub')
  ['../outside/a.zip', 'sub/../../outside/a.zip', '..\\outside\\a.zip', File.join(outside, 'a.zip'),
   saves + '../outside/a.zip', Dir.pwd + '-2/a.zip', 'link/a.zip', 'link.zip', '', '.', Dir.pwd, nil].each do |path|
    check(HTTPLite.download('http://h/a.zip', path)[:status] == 0, "accepted #{path.inspect}")
  end
  check(HTTPLite.calls.empty?, 'the server was asked for a file with nowhere to go')
  check((Dir.entries(outside) - ['.', '..']).empty?, 'written outside the game')
  ['patch.zip', './sub/a.zip', 'sub\\b.zip', 'sub/../e.zip', File.join(Dir.pwd, 'c.zip'), saves + 'd.zip'].each do |path|
    check(HTTPLite.download('http://h/a.zip', path)[:status] == 200, "refused #{path.inspect}")
    check(File.file?(path.tr('\\', '/')) && on_disk(path.tr('\\', '/')) == HTTPLite.content, "not written: #{path.inspect}")
  end
end

scenario('file_download_too_big') do
  target = file_server(2 * MEGABYTE)
  FGplayNetworkShim.send(:remove_const, :DOWNLOAD_LIMIT) if FGplayNetworkShim.const_defined?(:DOWNLOAD_LIMIT)
  FGplayNetworkShim.const_set(:DOWNLOAD_LIMIT, MEGABYTE)
  check(HTTPLite.download('http://h/patch.zip', target)[:status] == 0, 'no limit')
  check(HTTPLite.calls.length == 1, 'the rest was asked for anyway')
  HTTPLite.ranges = false
  check(HTTPLite.download('http://h/patch.zip', target)[:status] == 0, 'no limit without ranges')
  check(left_behind(target).empty?, "left behind: #{left_behind(target).inspect}")
end

scenario('file_download_offline') do
  setup(:policy => 'certified_offline', :server => FILE_SERVER)
  target = File.join(ARGV[1], 'patch.zip')
  check(empty_response?(HTTPLite.download('http://h/patch.zip', target)), 'offline answer')
  check(HTTPLite.calls.empty? && !File.exist?(target), 'offline download')
end

# --- loading (C-T11, C-T12, C-R1, C-R7, C-R14) ---------------------------------------------

scenario('reload_without_stacking') do
  setup({})
  sink = WarningSink.new
  $VERBOSE = true
  $stderr = sink
  load SCRIPT
  $stderr = STDERR
  $VERBOSE = false
  check(sink.text.empty?, "warnings on reload: #{sink.text}")
  HTTP.get('http://h')
  check(HTTPLite.calls.length == 1, "one HTTP.get made #{HTTPLite.calls.length} native calls")
  HTTPLite.answer = MKXPError.new('x')
  MKXP.log.clear
  HTTPLite.get('u')
  check(MKXP.log.length == 1, 'error logged by more than one layer')
end

scenario('without_httplite') do
  setup(:no_native => true)
  check(HTTP.get('http://h') == '' && HTTP.post('http://h') == '', 'HTTP without HTTPLite')
  check(MKXP.log.any? { |line| line.include?('HTTPLite') }, 'missing HTTPLite not logged')
  check(HTTP.download('h', 'x', '/tmp/a') == 200, 'download without HTTPLite')
end

scenario('without_httplite_offline') do
  setup(:no_native => true, :policy => 'certified_offline')
  check(HTTP.get('http://h') == '' && HTTP.download('h', 'x', '/tmp/a') == 0, 'offline without HTTPLite')
end

scenario('without_mkxp') do
  setup(:no_engine => true, :policy => 'certified_offline')
  check(HTTP.get('http://h') == '' && empty_response?(HTTPLite.get('u')), 'offline without MKXP')
end

scenario('without_mkxp_online') do
  define('class MKXPError < Exception; end')
  setup(:no_engine => true)
  HTTPLite.answer = MKXPError.new('x')
  check(empty_response?(HTTPLite.get('u')) && HTTP.get('h') == '', 'errors without MKXP')
end

scenario('mkxp_without_puts') do
  define('class MKXPError < Exception; end; module MKXP; end')
  setup(:no_engine => true, :policy => 'certified_offline')
  check(HTTP.get('http://h') == '', 'MKXP without puts')
end

scenario('http_is_a_module') do
  setup({})
  check(HTTP.instance_of?(Module), 'HTTP must be a Module, not a class')
  [:get, :post, :download].each do |name|
    check(HTTP.respond_to?(name), "HTTP.#{name} is not public")
  end
  check(HTTP.method(:download).arity == -4, 'download must take three or four arguments')
end

scenario('game_http_wins') do
  setup({})
  define("module HTTP; def self.get(*args); :game; end; end")
  check(HTTP.get('x') == :game, "the game's own HTTP.get must win")
end

# --- sockets -------------------------------------------------------------------
# A pipe stands in for the connection: the classes only need a descriptor.

def connected_socket
  setup({})
  [:Socket, :TCPSocket, :IPSocket, :BasicSocket].each do |name|
    Object.send(:remove_const, name) if Object.const_defined?(name)
  end
  FGplayNetworkShim.install_socket_classes
  theirs = IO.pipe
  $keep_open = theirs
  socket = BasicSocket.for_fd(theirs[0].fileno, 'r')
  socket.binmode
  theirs[1].sync = true
  [socket, theirs[1]]
end

def within(seconds, what)
  answer = nil
  check(Thread.new { answer = yield }.join(seconds), "#{what} never ended")
  answer
end

scenario('peeked_bytes_are_read_again') do
  socket, server = connected_socket
  server.write("HEADbody")
  check(socket.recv(4, Socket::MSG_PEEK) == 'HEAD', 'peek')
  check(socket.nread == 8, "peeked bytes still count as waiting, got #{socket.nread}")
  check(IO.select([socket], nil, nil, 0), 'select must see the peeked bytes')
  check(within(3, 'the read after a peek') { socket.recv(4) } == 'HEAD', 'recv after peek')
  check(socket.recv(4) == 'body', 'the rest')
  check(socket.nread == 0 && !socket.ready?, 'nothing is left')
end

scenario('peek_waits_for_the_whole_header') do
  socket, server = connected_socket
  server.write('HE')
  check(socket.recv(4, Socket::MSG_PEEK) == 'HE', 'what has arrived')
  server.write('AD!')
  check(socket.recv(4, Socket::MSG_PEEK) == 'HEAD', 'a second peek sees what came later')
  check(socket.recv_nonblock(4, Socket::MSG_PEEK) == 'HEAD', 'peek without waiting')
  check(socket.nread == 5, "all five bytes are waiting, got #{socket.nread}")
  check(socket.read(5) == 'HEAD!', 'IO#read sees them too')
end

scenario('peek_after_the_server_left') do
  socket, server = connected_socket
  server.write('bye')
  server.close
  check(socket.recv(16, Socket::MSG_PEEK) == 'bye', 'peek')
  check(socket.nread == 3, "waiting bytes, got #{socket.nread}")
  check(socket.recv(16) == 'bye', 'last bytes')
  check(socket.nread == 0, 'nothing waits at the end')
  check(socket.recv(16, Socket::MSG_PEEK) == '' && socket.recv(16) == '', 'closed connection')
end

# --- runner ------------------------------------------------------------------
requested = ARGV[0]
if requested.nil? || requested == '--list'
  $scenarios.each { |name, body| puts name }
else
  entry = $scenarios.find { |name, body| name == requested }
  raise "unknown scenario #{requested}" unless entry
  entry[1].call
  puts "PASS #{requested} (Ruby #{RUBY_VERSION})"
end
