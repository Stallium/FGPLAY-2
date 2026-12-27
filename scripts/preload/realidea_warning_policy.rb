# realidea_warning_policy.rb
#
# Realidea's Ruby 3 scripts emit a small set of known parser and legacy
# compatibility warnings many times while booting. Group only those known
# signatures so Xcode remains useful; unknown warnings and every exception
# continue to reach the original stream unchanged.

realidea_warning_profile = begin
  ENV['MKXPZ_CERTIFIED_RUNTIME_PROFILE'].to_s
rescue StandardError
  ''
end

if realidea_warning_profile == 'pokemon_realidea'
  module RPGMRRealideaWarningPolicy
    PATTERNS = [
      [/warning: already initialized constant\b/, 'constant_redefinition'],
      [/warning: previous definition of\b/, 'constant_previous_definition'],
      [
        /warning: found (?:[`']?= literal[`']?|=) in conditional, should be ==/,
        'legacy_conditional_parse'
      ],
      [/warning: encountered \r in middle of line/, 'embedded_carriage_return'],
      [/warning: assigned but unused variable\b/, 'unused_variable'],
      [/warning: method redefined; discarding old\b/, 'method_redefinition'],
      [/warning: key .+ is duplicated and overwritten\b/, 'duplicate_hash_key']
    ].freeze

    @counts = {}
    @last_reported = {}
    @original_stderr = nil

    class GroupedStream
      def initialize(target)
        @target = target
        @buffer = ''
      end

      def write(value)
        text = value.to_s
        @buffer << text
        flush_complete_lines
        text.length
      end

      def puts(*args)
        if args.empty?
          write("\n")
        else
          args.each do |arg|
            write(arg.to_s)
            write("\n")
          end
        end
        nil
      end

      def print(*args)
        args.each { |arg| write(arg.to_s) }
        nil
      end

      def <<(value)
        write(value)
        self
      end

      def flush
        unless @buffer.empty?
          forward_or_group(@buffer)
          @buffer = ''
        end
        @target.flush if @target.respond_to?(:flush)
        nil
      end

      def sync
        @target.sync if @target.respond_to?(:sync)
      end

      def sync=(value)
        @target.sync = value if @target.respond_to?(:sync=)
      end

      def tty?
        @target.respond_to?(:tty?) ? @target.tty? : false
      end

      def method_missing(method_name, *args, &block)
        @target.send(method_name, *args, &block)
      end

      def respond_to?(method_name, include_private = false)
        super || @target.respond_to?(method_name, include_private)
      end

      private

      def flush_complete_lines
        while (newline_index = @buffer.index("\n"))
          line = @buffer.slice!(0, newline_index + 1)
          forward_or_group(line)
        end
      end

      def forward_or_group(line)
        return if RPGMRRealideaWarningPolicy.consume?(line, @target)

        @target.write(line)
      end
    end

    class << self
      def install!
        @original_stderr = $stderr
        $stderr = GroupedStream.new($stderr) unless $stderr.is_a?(GroupedStream)

        if defined?(Warning) && Warning.respond_to?(:warn)
          class << Warning
            unless method_defined?(:rpgmr_realidea_warn_without_grouping)
              alias_method :rpgmr_realidea_warn_without_grouping, :warn

              def warn(*args)
                text = args.empty? ? '' : args.first.to_s
                return if RPGMRRealideaWarningPolicy.consume?(text)

                rpgmr_realidea_warn_without_grouping(*args)
              end
              ruby2_keywords(:warn) if respond_to?(:ruby2_keywords, true)
            end
          end
        end

        at_exit { report_final_counts }
      end

      def consume?(text, target = nil)
        label = signature(text)
        return false unless label

        count = (@counts[label] || 0) + 1
        @counts[label] = count
        report(label, count, false, target) if power_of_two?(count)
        true
      rescue StandardError
        false
      end

      def report_final_counts
        @counts.each do |label, count|
          next if @last_reported[label] == count

          report(label, count, true, @original_stderr)
        end
      rescue StandardError
        nil
      end

      private

      def signature(text)
        value = text.to_s
        PATTERNS.each do |pattern, label|
          return label if value =~ pattern
        end
        nil
      end

      def power_of_two?(count)
        count > 0 && (count & (count - 1)).zero?
      end

      def report(label, count, final, target)
        @last_reported[label] = count
        payload = '[RUBY_WARNING] profile=pokemon_realidea'
        payload += " signature=#{label} count=#{count}"
        payload += ' final=1' if final

        if defined?(System) && System.respond_to?(:puts)
          System.puts(payload)
        elsif target && target.respond_to?(:write)
          target.write("#{payload}\n")
        elsif @original_stderr && @original_stderr.respond_to?(:write)
          @original_stderr.write("#{payload}\n")
        end
        nil
      rescue StandardError
        nil
      end
    end
  end

  RPGMRRealideaWarningPolicy.install!
end
