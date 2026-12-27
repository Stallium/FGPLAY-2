# Ruby 1.8-compatible adversarial exception inputs. No game files or saves.
# Each setup runs alone before collect and asserts semantic output afterward.
$report_cases = []
def report_case(name, setup, fragment, expected_trace, count_key=nil, alert=nil)
  $report_cases << [name, setup, fragment, expected_trace, count_key, alert]
end
report_case('normal', "RuntimeError.new('normal-error')", 'normal-error', nil)
report_case('event_ivar_preferred', %q{
  e=RuntimeError.new('base-message'); e.instance_variable_set(:@event_message,'preferred-event'.freeze)
  def e.event_message; raise 'accessor-must-not-run'; end
  e
}, 'preferred-event', nil)
report_case('event_accessor_raises', %q{
  e=RuntimeError.new('event-fallback'); def e.event_message; raise 'bad-event'; end; e
}, 'event-fallback', nil)
report_case('event_accessor_string', %q{
  e=RuntimeError.new('unused-message'); def e.event_message; 'event-accessor-detail'; end; e
}, 'event-accessor-detail', nil)
report_case('full_message_zero_arguments', %q{
  e=RuntimeError.new('base-message')
  def e.full_message(*args)
    $full_message_args << args.size
    raise 'wrong-full-message-arity' unless args.empty?
    'full-message-zero-args'
  end
  e
}, 'base-message', nil, 'full_message')
report_case('full_message_raises', %q{
  e=RuntimeError.new('full-message-fallback'); def e.full_message; raise 'bad-full'; end; e
}, 'full-message-fallback', nil)
report_case('full_message_non_string', %q{
  e=RuntimeError.new('nonstring-fallback'); def e.full_message; 73; end; e
}, 'nonstring-fallback', nil)
report_case('message_raises', %q{
  e=RuntimeError.new('to-s-fallback'); def e.full_message; raise 'bad-full'; end
  def e.message; raise 'bad-message'; end
  def e.to_s; 'to-s-fallback'; end
  e
}, 'to-s-fallback', nil)
report_case('message_and_to_s_raise', %q{
  e=RuntimeError.new('hidden-message'); def e.full_message; raise 'bad-full'; end
  def e.message; raise 'bad-message'; end
  def e.to_s; raise 'bad-to-s'; end
  e
}, 'Exception details are unavailable.', nil)
report_case('backtrace_nil', %q{e=RuntimeError.new('nil-trace');def e.backtrace;nil;end;e}, 'nil-trace', [])
report_case('backtrace_nonarray', %q{e=RuntimeError.new('wrong-trace');def e.backtrace;'not-an-array';end;e}, 'wrong-trace', [])
report_case('backtrace_mixed', %q{
  e=RuntimeError.new('mixed-trace'); def e.backtrace; ['one.rb:1', 73, nil, 'two.rb:2'.freeze]; end; e
}, 'mixed-trace', ['one.rb:1','two.rb:2'])
report_case('backtrace_frozen', %q{
  e=RuntimeError.new('frozen-trace'); def e.backtrace; ['frozen.rb:3'.freeze].freeze; end; e
}, 'frozen-trace', ['frozen.rb:3'])
report_case('backtrace_raises', %q{e=RuntimeError.new('raised-trace');def e.backtrace;raise 'bad-trace';end;e}, 'raised-trace', [])
report_case('formatter_missing', "RuntimeError.new('missing-formatter-fallback')", 'missing-formatter-fallback', nil)
report_case('formatter_raises', %q{
  Object.class_eval do
    def pbGetExceptionMessage(*args); raise 'bad-pb-formatter'; end
    private :pbGetExceptionMessage
  end
  RuntimeError.new('pb-fallback')
}, 'pb-fallback', nil)
report_case('formatter_non_string', %q{
  Object.class_eval do
    def pbGetExceptionMessage(*args); 99; end
    private :pbGetExceptionMessage
  end
  RuntimeError.new('pb-nonstring-fallback')
}, 'pb-nonstring-fallback', nil)
report_case('formatter_success', %q{
  Object.class_eval do
    def pbGetExceptionMessage(*args); 'pb-formatted-detail'; end
    private :pbGetExceptionMessage
  end
  RuntimeError.new('unused-formatter-message')
}, 'pb-formatted-detail', nil)

report_case('ansi_full_log_plain_alert', %q{
  e=RuntimeError.new('unknown encoding name - ')
  $full_log_source="anil.rb:22: \e[1munknown encoding name -  (\e[1;4mRuntimeError\e[m)\n\tfrom parent.rb:8".freeze
  def e.full_message; $full_log_source; end
  def e.backtrace; ['anil.rb:22'.freeze, 'parent.rb:8'.freeze].freeze; end
  e
}, 'unknown encoding name - ', ['anil.rb:22','parent.rb:8'], 'full_log', 'unknown encoding name - ')
report_case('full_message_only_fallback', %q{
  e=RuntimeError.new('unavailable')
  $full_log_source="only.rb:2: \e[1mfallback detail\e[m (RuntimeError)\n\tfrom caller.rb:7".freeze
  def e.full_message; $full_log_source; end
  def e.message; raise 'bad-message'; end
  def e.to_s; raise 'bad-to-s'; end
  def e.backtrace; ['only.rb:2', 'caller.rb:7']; end
  e
}, 'fallback detail', ['only.rb:2','caller.rb:7'], 'full_fallback', 'fallback detail')
report_case('ansi_message_osc', %q{
  e=RuntimeError.new("\e[1mfirst\e[m \e]8;;https://invalid.example\aEspa\303\261a\e]8;;\e" + [92,0].pack('C*'))
  def e.full_message; nil; end
  e
}, 'first', nil, nil, "first Espa\303\261a")
report_case('shared_full_message_multiline', %q{
  $full_log_source="line one\nline two".freeze
  e=RuntimeError.new($full_log_source)
  def e.full_message; $full_log_source; end
  e
}, 'line one', nil, 'full_log', "line one\nline two")
report_case('event_priority_with_ansi', %q{
  e=RuntimeError.new('unused-base')
  e.instance_variable_set(:@event_message,"\e[1mevent detail\e[m\nsecond line".freeze)
  def e.event_message; raise 'accessor-must-not-run'; end
  def e.full_message; $unexpected_full_message += 1; raise 'full-must-not-run'; end
  e
}, 'event detail', nil, 'priority', "event detail\nsecond line")
report_case('formatter_priority_with_ansi', %q{
  Object.class_eval do
    def pbGetExceptionMessage(*args); "\e[1mEssentials detail\e[m".freeze; end
    private :pbGetExceptionMessage
  end
  e=RuntimeError.new('unused-base')
  def e.full_message; $unexpected_full_message += 1; raise 'full-must-not-run'; end
  e
}, 'Essentials detail', nil, 'priority', 'Essentials detail')

# The host selects a case and evaluates this setup under rb_eval_string_protect.
def report_prepare(index)
  begin
    Object.class_eval { remove_method(:pbGetExceptionMessage) }
  rescue NameError
  end
  $full_message_args=[]
  $full_log_source=nil
  $unexpected_full_message=0
  row=$report_cases[index]
  $report_exc=eval(row[1])
  row
end

# Evaluated after C++ collect; never substitute formatter failure for $!.
def report_check(index)
  row=$report_cases[index]
  result=$report_result
  problems=[]
  if ['formatter_raises','formatter_non_string','formatter_success'].include?(row[0])
    problems << 'formatter not private' unless Object.private_method_defined?(:pbGetExceptionMessage)
  end
  problems << 'array shape' unless result.kind_of?(Array) && result.size==5
  problems << 'classname' unless result[0]=='RuntimeError'
  problems << 'detail type' unless result[1].kind_of?(String)
  problems << 'empty detail' unless result[1].kind_of?(String) && result[1].size>0
  problems << 'detail fragment' if row[2] && !result[1].include?(row[2])
  problems << 'trace type' unless result[2].kind_of?(Array)
  problems << 'trace member' unless result[2].kind_of?(Array) && result[2].all? {|x|x.kind_of?(String)}
  problems << 'trace semantics' if row[3] && result[2]!=row[3]
  problems << 'alert type' unless $report_alert.kind_of?(String)
  problems << 'terminal control in alert' if $report_alert.include?("\e") || $report_alert.include?("\000")
  problems << 'alert exact text' if row[5] && $report_alert!=row[5]
  if row[4]=='full_message'
    problems << 'full_message argc' unless $full_message_args==[0]
    problems << 'full log retained' unless result[3]=='full-message-zero-args'
  end
  if ['full_log','full_fallback'].include?(row[4])
    problems << 'full log changed/copied' unless result[3].equal?($full_log_source) && result[3].frozen?
    problems << 'full fallback classification' unless result[4]==(row[4]=='full_fallback')
  end
  if row[4]=='priority'
    problems << 'Essentials priority changed' unless $unexpected_full_message==0 && result[3].nil?
  end
  raise 'case '+row[0]+': '+problems.join(', ') unless problems.empty?
  row[0]
end
