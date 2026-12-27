# Synthetic, ASCII-only, Ruby 1.8 compatible. No game or user files.
module RPGMRStdioFixture
  def self.path(name)
    ENV.fetch('RPGMR_STDIO_ROOT') + '/' + name
  end
  def self.check(name, condition)
    File.open(path('ruby-results'), 'a') { |f| f.puts('STDIO_CHECK ' + name + ' ' + (condition ? 'PASS' : 'FAIL')) }
    raise 'STDIO check failed: ' + name unless condition
  end
  def self.bytes(name)
    File.open(path(name), 'rb') { |f| f.read }
  end
  def self.run(step)
    check('filenos-' + step, [STDIN.fileno, STDOUT.fileno, STDERR.fileno] == [0, 1, 2]) unless step == 'close'
    case step
    when 'fresh'
      check('fresh-input-position', STDIN.pos == 0)
      check('fresh-output-position', STDOUT.pos == 0)
      check('fresh-error-position', STDERR.pos == 0)
      check('fresh-constant', !Object.const_defined?(:RPGMR_STDIO_SESSION_A))
    when 'input'
      check('gets', STDIN.gets == "alpha\n")
      STDIN.rewind
      check('sysread', STDIN.sysread(5) == 'alpha')
      STDIN.rewind
      @reader = IO.for_fd(0, 'r')
      check('reader-alias-fileno', @reader.fileno == 0)
      check('reader-alias-sysread', @reader.sysread(5) == 'alpha')
      STDIN.rewind
    when 'output'
      STDOUT.sync = true
      STDERR.sync = true
      check('write-length', STDOUT.write('WRITE|') == 6)
      check('syswrite-length', STDOUT.syswrite('RAW|') == 4)
      @writer = IO.for_fd(1, 'w')
      @writer.sync = true
      check('writer-alias-fileno', @writer.fileno == 1)
      @writer.write('ALIAS|')
      STDOUT.flush
      check('output-bytes', bytes('session-out') == 'WRITE|RAW|ALIAS|')
      STDERR.write('PRIVATE-ERR|')
      STDERR.flush
      check('error-bytes', bytes('session-err') == 'PRIVATE-ERR|')
    when 'dup'
      @duplicate = STDOUT.dup
      check('dup-fd-distinct', @duplicate.fileno >= 3)
      @duplicate.sync = true
      @duplicate.syswrite('DUP|')
      @duplicate.close
      check('dup-close-original-valid', !STDOUT.closed?)
      STDOUT.flush
      check('dup-bytes', bytes('session-out') == 'WRITE|RAW|ALIAS|DUP|')
    when 'fcntl'
      require 'fcntl'
      before = STDOUT.fcntl(Fcntl::F_GETFL, 0)
      STDOUT.fcntl(Fcntl::F_SETFL, before | Fcntl::O_NONBLOCK)
      check('fcntl-private-status-set', (STDOUT.fcntl(Fcntl::F_GETFL, 0) & Fcntl::O_NONBLOCK) != 0)
      STDOUT.fcntl(Fcntl::F_SETFL, before)
      check('fcntl-private-status-restored', STDOUT.fcntl(Fcntl::F_GETFL, 0) == before)
    when 'reopen-path'
      STDOUT.reopen(path('path-reopen'), 'w+')
      STDOUT.sync = true
      check('reopen-path-logical', STDOUT.fileno == 1)
      STDOUT.write('PATH|')
      STDOUT.flush
      check('reopen-path-bytes', bytes('path-reopen') == 'PATH|')
      check('old-output-preserved', bytes('session-out') == 'WRITE|RAW|ALIAS|DUP|')
    when 'reopen-io'
      io = File.open(path('io-reopen'), 'w+')
      STDOUT.reopen(io)
      io.close
      STDOUT.sync = true
      check('reopen-io-logical', STDOUT.fileno == 1)
      STDOUT.syswrite('IO|')
      STDOUT.flush
      check('reopen-io-bytes', bytes('io-reopen') == 'IO|')
    when 'reopen-existing'
      File.open(path('existing-reopen'), 'wb') { |f| f.write('OLD-CONTENT-MUST-BE-TRUNCATED') }
      STDOUT.reopen(path('existing-reopen'), 'w+')
      STDOUT.sync = true
      check('reopen-existing-logical', STDOUT.fileno == 1)
      check('reopen-existing-truncated', bytes('existing-reopen') == '')
      STDOUT.write('REPLACED|')
      STDOUT.flush
      check('reopen-existing-bytes', bytes('existing-reopen') == 'REPLACED|')
    when 'gc'
      100.times { |i| File.open(path('gc-file'), 'w') { |f| f.write(i.to_s) } }
      GC.start
      GC.start
      check('gc-live-stdout', !STDOUT.closed? && STDOUT.fileno == 1)
      STDOUT.write('GC|')
      STDOUT.flush
      check('gc-output-bytes', bytes('io-reopen') == 'IO|GC|')
    when 'close'
      STDOUT.close
      check('stdout-close-state', STDOUT.closed?)
      raised = false
      begin
        STDOUT.write('FORBIDDEN')
      rescue IOError
        raised = true
      end
      check('closed-write-error', raised)
      # Reopening a closed Ruby IO is version-dependent: inventory, not a gate.
      observation = 'not-attempted'
      begin
        STDOUT.reopen(path('after-close'), 'w+')
        STDOUT.sync = true
        STDOUT.write('AFTER|')
        STDOUT.flush
        check('close-reopen-bytes', bytes('after-close') == 'AFTER|')
        observation = 'reopened fileno=' + STDOUT.fileno.to_s
      rescue IOError, Errno::EBADF => e
        observation = e.class.to_s
      end
      File.open(path('ruby-results'), 'a') { |f| f.puts('STDIO_ORACLE close_reopen=' + observation + ' ruby=' + RUBY_VERSION) }
      Object.const_set(:RPGMR_STDIO_SESSION_A, true)
    else
      raise 'Unknown fixture step ' + step
    end
  rescue Exception => e
    STDERR.puts('STDIO_FIXTURE_EXCEPTION ' + step + ' ' + e.class.to_s + ': ' + e.message.to_s)
    STDERR.flush
    raise
  end
end
