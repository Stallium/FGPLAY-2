# Appended to the existing ASCII Ruby 1.8 compatible STDIO fixture.
module RPGMRStdioFixture
  class << self
    alias original_stdio_run run
    def run(step)
      return original_stdio_run(step) unless step == 'private-io-extra'
      check('extra-fresh-global', !defined?($rpgmr_private_io_A))
      check('extra-fresh-constant', !Object.const_defined?(:RPGMR_PRIVATE_IO_A))
      check('extra-logical-stdio', [STDIN.fileno, STDOUT.fileno, STDERR.fileno] == [0, 1, 2])
      $rpgmr_private_io_A = true
      Object.const_set(:RPGMR_PRIVATE_IO_A, true)
      ['getpid', 'write'].each do |operation|
        outcome = 'returned'
        begin
          if operation == 'getpid'
            syscall(20)
          else
            syscall(4, 1, 'FORBIDDEN-SYSCALL', 17)
          end
        rescue SystemCallError => e
          outcome = 'SystemCallError:' + e.errno.to_s
        rescue NotImplementedError
          outcome = 'NotImplementedError'
        end
        expected = RUBY_VERSION.split('.')[0] == '3' ? 'NotImplementedError' : 'SystemCallError:45'
        check('extra-syscall-' + operation, outcome == expected)
        File.open(path('ruby-results'), 'a') { |f| f.puts('PRIVATE_IO_ORACLE syscall=' + operation + ' result=' + outcome + ' ruby=' + RUBY_VERSION) }
      end
      check('extra-syscall-no-output', bytes('session-out') == '')
      STDIN.rewind
      selected = IO.select([STDIN], nil, nil, 0)
      check('extra-select-stdin', selected && selected[0].include?(STDIN))
      @private_io_stage = 'require-fcntl'
      require 'fcntl'
      @private_io_stage = 'IO.pipe'
      reader, writer = IO.pipe
      high = nil
      begin
        @private_io_stage = 'F_DUPFD'
        minimum = ENV.fetch('RPGMR_PRIVATE_IO_SELECT_MIN_FD').to_i
        check('extra-select-host-config', minimum == 128 && Fcntl::F_DUPFD == 0)
        fd = reader.fcntl(Fcntl::F_DUPFD, minimum)
        high = IO.for_fd(fd, 'r')
        check('extra-select-high-fd', high.fileno >= minimum && high.fileno < 256)
        @private_io_stage = 'IO.select-mixed'
        writer.sync = true
        check('extra-select-pipe-write', writer.write('PIPE') == 4)
        selected = IO.select([STDIN, high], nil, nil, 0)
        check('extra-select-mixed-stdin', selected && selected[0].include?(STDIN))
        check('extra-select-mixed-high', selected && selected[0].include?(high))
        check('extra-select-pipe-read', high.sysread(4) == 'PIPE')
        File.open(path('ruby-results'), 'a') { |f| f.puts('PRIVATE_IO_ORACLE select_high_fd=' + high.fileno.to_s + ' private_stdin=0') }
      ensure
        high.close if high && !high.closed?
        reader.close unless reader.closed?
        writer.close unless writer.closed?
      end
      check('extra-select-high-closed', high.closed?)
      # Intentionally retain a regular Ruby File until VM cleanup; the host
      # verifies its final bytes, resource quiescence and A/B fresh state.
      @private_io_leftover = File.open(path('regular-leftover'), 'w')
      check('extra-regular-file-write', @private_io_leftover.write('LEFTOVER-BYTE') == 13)
    rescue Exception => e
      STDERR.puts('PRIVATE_IO_FIXTURE_EXCEPTION stage=' + @private_io_stage.to_s + ' ' + e.class.to_s + ': ' + e.message.to_s)
      STDERR.flush
      raise
    end
  end
end
