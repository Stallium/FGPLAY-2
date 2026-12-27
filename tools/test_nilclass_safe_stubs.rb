# Behaviour tests for scripts/postload/nilclass_safe_stubs.rb
# Ruby 1.8.7 syntax on purpose: the same file runs on 1.8.7, 1.9.3 and 3.1.
#
# The script changes NilClass for the rest of the process, so each scenario
# runs in its own interpreter:
#   ruby test_nilclass_safe_stubs.rb --list
#   ruby test_nilclass_safe_stubs.rb SCENARIO [WORK_DIR]
# Scripts/ios-engine/test-compat-stubs.py runs every scenario on every Ruby.

ENGINE_ROOT = File.expand_path('..', File.dirname(__FILE__))
SCRIPT = File.join(ENGINE_ROOT, 'scripts', 'postload', 'nilclass_safe_stubs.rb')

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

# Collects warnings (Ruby writes them to $stderr.write).
class WarningSink
  attr_reader :text
  def initialize; @text = ''; end
  def write(*parts); parts.each { |part| @text << part.to_s }; 0; end
  def flush; self; end
end

def with_warnings_captured
  sink = WarningSink.new
  old_verbose = $VERBOSE
  $VERBOSE = true
  $stderr = sink
  yield
  sink.text
ensure
  $stderr = STDERR
  $VERBOSE = old_verbose
end

def install_log
  Object.const_set(:MKXP, Module.new) unless Object.const_defined?(:MKXP)
  log = []
  meta = class << MKXP; self; end
  meta.send(:define_method, :puts) { |text| log << text.to_s }
  log
end

def same_value?(actual, expected)
  actual.class == expected.class && actual == expected
end

# The specification's table: [name, accepted arguments, expected value].
# '0' = none, 'n' = any number, '1' = exactly one (value depends on it).
EMPTY = :__empty_text__
LIST = :__empty_list__
ARGUMENT = :__argument__
PAIR = :__argument_and_zero__
TABLE = []
def rows(arity, value, names)
  names.each { |name| TABLE << [name, arity, value] }
end
# 1. arithmetic, shifts, division
rows('n', 0, ['%', '*', '**', '-', '/', '<<', '|', 'div', 'modulo', 'remainder'])
rows('1', 0, ['>>'])
rows('1', ARGUMENT, ['+'])
rows('n', LIST, ['divmod'])
rows('n', 0.0, ['fdiv', 'quo'])
# 2. comparison and coercion
rows('n', true, ['<'])
rows('n', false, ['<=', '>', '>='])
rows('1', 0, ['<=>'])
rows('n', -1, ['casecmp'])
rows('1', PAIR, ['coerce'])
# 3. magnitude and rounding
rows('0', 0, ['abs', 'abs2', 'angle', 'arg', 'conj', 'conjugate', 'denominator',
              'hex', 'imag', 'imaginary', 'oct', 'ord', 'phase', 'real'])
rows('n', 0, ['ceil', 'floor', 'round', 'truncate'])
# 4. numeric predicates
rows('0', true, ['even?', 'finite?', 'infinite?', 'nan?', 'zero?'])
rows('0', false, ['integer?', 'nonzero?', 'odd?', 'real?'])
# 5. succession and numeric loops
rows('n', 0, ['downto', 'step', 'times', 'upto'])
rows('0', 0, ['next', 'pred', 'succ'])
# 6. identity
rows('0', 0, ['hash'])
rows('0', nil, ['id'])
rows('0', EMPTY, ['inspect'])
# 7. implicit conversions
rows('0', LIST, ['to_ary'])
rows('0', 0, ['to_int'])
rows('0', EMPTY, ['to_str'])
# 8. text transformations
rows('n', EMPTY, ['center', 'chomp', 'concat', 'crypt', 'delete', 'encode',
                  'force_encoding', 'gsub', 'insert', 'ljust', 'replace', 'rjust',
                  'slice', 'squeeze', 'sub', 'tr', 'tr_s'])
rows('0', EMPTY, ['capitalize', 'chop', 'chr', 'clear', 'downcase', 'dump', 'lstrip',
                  'reverse', 'rstrip', 'strip', 'swapcase', 'upcase'])
# 9. bang variants
rows('n', EMPTY, ['chomp!', 'delete!', 'encode!', 'gsub!', 'slice!', 'sub!', 'tr!', 'tr_s!'])
rows('0', EMPTY, ['chop!', 'downcase!', 'lstrip!', 'reverse!', 'rstrip!', 'strip!',
                  'swapcase!', 'upcase!'])
rows('0', nil, ['capitalize!'])
# 10. questions about text
rows('0', true, ['ascii_only?', 'empty?', 'valid_encoding?'])
rows('0', 0, ['bytesize', 'length', 'size'])
rows('n', 0, ['count', 'getbyte', 'setbyte', 'sum'])
rows('n', false, ['end_with?', 'include?', 'start_with?'])
rows('n', nil, ['index', 'match', 'rindex'])
# 11. splitting text
rows('0', EMPTY, ['bytes', 'chars', 'codepoints'])
rows('n', EMPTY, ['lines'])
rows('n', LIST, ['partition', 'rpartition', 'scan', 'split', 'unpack'])
# 12. text iterators
rows('n', EMPTY, ['each', 'each_byte', 'each_char', 'each_codepoint', 'each_line'])
# 13. Essentials accessors
rows('0', nil, ['defaultBGM', 'defaultBGS'])

NEVER_DEFINED = ['[]', '[]=', 'push', 'pop', 'shift', 'unshift', 'first', 'last', 'map',
                 'select', 'each_with_index', 'keys', 'values', 'name', 'to_sym',
                 'to_hash', 'min', 'max', 'join', 'sort', 'merge', 'delete_at',
                 'compact', 'reverse_each', 'sqrt', 'to_proc']

def expected_for(value, argument)
  case value
  when EMPTY then ''
  when LIST then []
  when ARGUMENT then argument
  when PAIR then [argument, 0]
  else value
  end
end

def check_table
  check(TABLE.length == 140, "the table lists #{TABLE.length} methods, not 140")
  check(TABLE.map { |row| row[0] }.uniq.length == 140, 'duplicate table rows')
  marker = Object.new
  TABLE.each do |name, arity, value|
    check(nil.respond_to?(name), "nil does not respond to #{name}")
    check(NilClass.public_method_defined?(name), "NilClass##{name} is not public")
    if arity == '1'
      actual = nil.send(name, marker)
      expected = expected_for(value, marker)
      if value == ARGUMENT
        check(actual.equal?(marker), "nil.#{name}(x) is not x itself")
      elsif value == PAIR
        check(actual.is_a?(Array) && actual.length == 2 && actual[0].equal?(marker) &&
              same_value?(actual[1], 0), "nil.#{name}(x) is not [x, 0]")
      else
        check(same_value?(actual, expected), "nil.#{name}(x) gave #{actual.inspect}")
      end
    else
      expected = expected_for(value, nil)
      calls = arity == 'n' ? [[], [1], [1, 2]] : [[]]
      calls.each do |args|
        actual = nil.send(name, *args)
        check(same_value?(actual, expected),
              "nil.#{name}(#{args.length} args) gave #{actual.class}")
      end
    end
  end
end

scenario('table_values_and_arity') do
  log = install_log
  load SCRIPT
  check_table
  check(log.length == 1 && log[0].include?('140'), "summary line missing: #{log.inspect}")
end

scenario('control_values') do
  load SCRIPT
  check(nil.length == 0 && nil.size == 0 && nil.empty? == true, 'length/size/empty?')
  check(nil.downcase == '' && nil.split(',') == [] && nil.index('x').nil?, 'downcase/split/index')
  check(nil.gsub(/a/, 'b') == '', 'gsub')
  check(nil.times { raise 'times ran its block' } == 0, 'times')
  [:each, :each_byte, :each_char, :each_codepoint, :each_line].each do |name|
    check(nil.send(name) { raise "#{name} ran its block" } == '', name.to_s)
  end
  check(nil.upto(3) { raise 'upto ran' } == 0 && nil.downto(1) { raise 'downto ran' } == 0, 'upto/downto')
  check(nil.step(1, 2) { raise 'step ran' } == 0, 'step')
  check(same_value?(nil.round(2), 0) && same_value?(nil.fdiv(3), 0.0), 'round/fdiv')
  check(nil.capitalize!.nil? && nil.upcase! == '', 'capitalize!/upcase!')
  check(nil.bytes == '' && nil.chars == '' && nil.lines == '', 'bytes/chars/lines are text')
  check(nil.infinite? == true && nil.nan? == true && nil.integer? == false, 'predicates')
  check((nil < 1) == true && (nil <= 1) == false && (nil > 1) == false, 'comparisons')
end

scenario('mixed_arithmetic') do
  load SCRIPT
  check(same_value?(5 + nil, 5) && same_value?(5 - nil, 5) && same_value?(5 * nil, 0), 'int op nil')
  check(same_value?(2.5 * nil, 0.0) && same_value?(1.0 * nil, 0.0), 'float * nil')
  check((5 > nil) == true && (5 < nil) == false && (1 < nil) == false, 'int comparisons')
  check((5 <=> nil) == 1 && (nil <=> 5) == 0, '<=>')
  check(same_value?(nil + 3, 3) && nil + 'ab' == 'ab' && same_value?(nil - 3, 0) && same_value?(nil * 3, 0), 'nil op x')
  check(same_value?(1 + nil, 1), '1 + nil')
end

scenario('core_conversions') do
  load SCRIPT
  check('a' + nil == 'a', '"a" + nil')
  check([1] + nil == [1], '[1] + nil')
  check([1, nil, 2].flatten == [1, 2], 'flatten drops nil')
  check(File.join('a', nil) == 'a/', 'File.join')
  check(File.exist?(nil) == false, 'File.exist?(nil)')
  check(Dir.glob(nil) == [], 'Dir.glob(nil)')
  check('abc'.include?(nil) == true, 'include?(nil)')
  check([3, nil].max == 3, 'max')
  check(!raises?(StandardError) { [nil, 1].sort }, 'sort with nil')
  check([1, 2].zip(nil) == [[1, nil], [2, nil]], 'zip(nil)')
  check(([1, 2] & nil) == [], '& nil')
  check(same_value?(nil | false, 0), 'nil | false')
  check(nil.inspect == '' && [nil].inspect == '[]', 'inspect')
  check(nil.respond_to?(:to_str) == true, 'respond_to?(:to_str)')
end

# Value or exception class of an expression, to compare before/after loading.
def outcome
  [:value, yield]
rescue StandardError => error
  [:raised, error.class]
end

# Spec A.2.3, both columns: what each Ruby does with nil before the script
# loads (error classes differ per version) and the common result after.
scenario('core_effects_per_ruby') do
  v18 = RUBY_VERSION < '1.9'
  v19 = RUBY_VERSION >= '1.9' && RUBY_VERSION < '2.0'
  table = [
    ['"a" + nil', lambda { 'a' + nil }, [:raised, TypeError], [:value, 'a']],
    ['[1] + nil', lambda { [1] + nil }, [:raised, TypeError], [:value, [1]]],
    ['[1, nil, 2].flatten', lambda { [1, nil, 2].flatten }, [:value, [1, nil, 2]], [:value, [1, 2]]],
    ['File.exist?(nil)', lambda { File.exist?(nil) }, [:raised, TypeError], [:value, false]],
    ['File.join("a", nil)', lambda { File.join('a', nil) }, [:raised, TypeError], [:value, 'a/']],
    ['Dir.glob(nil)', lambda { Dir.glob(nil) }, [:raised, TypeError], [:value, []]],
    ['"abc".include?(nil)', lambda { 'abc'.include?(nil) }, [:raised, TypeError], [:value, true]],
    ['1 + nil', lambda { 1 + nil }, [:raised, TypeError], [:value, 1]],
    ['1.0 * nil', lambda { 1.0 * nil }, [:raised, TypeError], [:value, 0.0]],
    ['1 < nil', lambda { 1 < nil }, [:raised, ArgumentError], [:value, false]],
    ['5 > nil', lambda { 5 > nil }, [:raised, ArgumentError], [:value, true]],
    ['5 <=> nil', lambda { 5 <=> nil }, [:value, nil], [:value, 1]],
    ['nil <=> 5', lambda { nil <=> 5 }, v18 ? [:raised, NoMethodError] : [:value, nil], [:value, 0]],
    ['[3, nil].max', lambda { [3, nil].max }, [:raised, v18 ? NoMethodError : ArgumentError], [:value, 3]],
    ['[nil, 1].sort', lambda { [nil, 1].sort.length }, [:raised, v18 ? NoMethodError : ArgumentError], [:value, 2]],
    ['[1, 2].zip(nil)', lambda { [1, 2].zip(nil) }, [:raised, v19 ? NoMethodError : TypeError],
     [:value, [[1, nil], [2, nil]]]],
    ['[1, 2] & nil', lambda { [1, 2] & nil }, [:raised, TypeError], [:value, []]],
    ['nil | false', lambda { nil | false }, [:value, false], [:value, 0]],
    ['nil.inspect', lambda { nil.inspect }, [:value, 'nil'], [:value, '']],
    ['[nil].inspect', lambda { [nil].inspect }, [:value, '[nil]'], [:value, '[]']],
    ['nil.respond_to?(:to_str)', lambda { nil.respond_to?(:to_str) }, [:value, false], [:value, true]]
  ]
  table.each do |label, probe, without, with|
    found = outcome { probe.call }
    check(found == without, "before loading, #{label} gave #{found.inspect}, spec says #{without.inspect}")
  end
  load SCRIPT
  table.each do |label, probe, without, with|
    found = outcome { probe.call }
    check(found == with, "after loading, #{label} gave #{found.inspect}, spec says #{with.inspect}")
  end
end

scenario('core_left_alone') do
  probes = [
    ['Integer(nil)', lambda { Integer(nil) }],
    ['Array(nil)', lambda { Array(nil) }],
    ['[1, 2][nil]', lambda { [1, 2][nil] }],
    ['Time.at(nil)', lambda { Time.at(nil).class }],
    ['nil.to_s', lambda { nil.to_s }],
    ['nil.to_a', lambda { nil.to_a }],
    ['nil.to_i', lambda { nil.to_i }]
  ]
  before = probes.map { |label, probe| outcome { probe.call } }
  load SCRIPT
  probes.each_with_index do |(label, probe), index|
    after = outcome { probe.call }
    check(after == before[index], "#{label} changed: #{before[index].inspect} -> #{after.inspect}")
  end
end

scenario('still_missing') do
  load SCRIPT
  NEVER_DEFINED.each do |name|
    check(!nil.respond_to?(name), "nil unexpectedly responds to #{name}")
  end
  check(raises?(NoMethodError) { nil.push(1) }, 'push')
  check(raises?(NoMethodError) { nil.pop }, 'pop')
  check(raises?(NoMethodError) { nil.first }, 'first')
  check(raises?(NoMethodError) { nil.map { } }, 'map')
  check(raises?(NoMethodError) { nil[0] }, '[]')
  check(raises?(NoMethodError) { nil.keys }, 'keys')
  check(raises?(NoMethodError) { nil.name }, 'name')
  check(raises?(NoMethodError) { nil.to_sym }, 'to_sym')
  check(raises?(NoMethodError) { nil.each_with_index { } }, 'each_with_index')
  own = (NilClass.public_instance_methods(false) + NilClass.private_instance_methods(false) +
         NilClass.protected_instance_methods(false)).map { |m| m.to_s }
  check(!own.include?('method_missing') && !own.include?('respond_to_missing?'),
        'NilClass gained a catch-all')
  check(raises?(NoMethodError) { nil.zz_not_a_stub }, 'unknown names still raise')
end

scenario('natives_kept') do
  load SCRIPT
  check(nil.to_s == '' && nil.to_a == [] && same_value?(nil.to_i, 0) && same_value?(nil.to_f, 0.0),
        'to_s/to_a/to_i/to_f')
  if RUBY_VERSION >= '2.0'
    check(nil.to_h == {}, 'to_h')
  else
    check(raises?(NoMethodError) { nil.to_h }, 'to_h must stay absent before Ruby 2.0')
  end
  check(nil.nil? == true && (nil == nil) == true, 'nil?/==')
  check((nil & true) == false && (nil ^ true) == true, '&/^')
end

scenario('fresh_objects') do
  load SCRIPT
  first = nil.downcase
  first << 'x'
  check(nil.downcase == '' && !first.frozen?, 'downcase result reused or frozen')
  list = nil.split
  list << 1
  check(nil.split == [], 'split result reused')
  ary = nil.to_ary
  ary << 1
  check(nil.to_ary == [], 'to_ary result reused')
  check(!nil.to_str.equal?(nil.to_str), 'to_str returns the same object twice')
end

scenario('essentials_patterns') do
  load SCRIPT
  $PokemonTemp = nil
  stopped = false
  stopped = true unless $PokemonTemp.defaultBGM
  check(stopped, 'defaultBGM')
  check($PokemonTemp.defaultBGS.nil?, 'defaultBGS')
  x = nil
  x = x.id if !x.is_a?(Symbol) && x.respond_to?(:id)
  check(x.nil?, 'id detection')
end

scenario('game_definitions') do
  class NilClass
    def blank?; true; end
    def numeric?; false; end
    def downcase; 'X'; end
  end
  load SCRIPT
  check(nil.blank? == true && nil.numeric? == false, "the game's own NilClass methods were lost")
  check(nil.downcase == '', 'a listed method defined by the game was not replaced')
end

scenario('no_engine') do
  check(!Object.const_defined?(:MKXP), 'MKXP unexpectedly defined')
  load SCRIPT
  check(nil.length == 0, 'loaded without MKXP')
end

scenario('engine_without_puts') do
  Object.const_set(:MKXP, Module.new)
  load SCRIPT
  check(nil.length == 0, 'loaded with an MKXP that has no puts')
end

scenario('reload_quietly') do
  log = install_log
  warnings = with_warnings_captured do
    load SCRIPT
    load SCRIPT
  end
  check(warnings.empty?, "warnings while loading twice: #{warnings}")
  check_table
  check(log.length == 2, 'one summary line per load expected')
end

scenario('first_use_trace') do
  ENV['FGPLAY_NIL_STUBS_TRACE'] = '1'
  log = install_log
  load SCRIPT
  ENV.delete('FGPLAY_NIL_STUBS_TRACE')
  log.clear
  nil.downcase
  nil.downcase
  nil.length
  check_value = nil + 4
  check(check_value == 4, 'traced + changed its value')
  check(log.length == 3, "expected one line per first use, got #{log.inspect}")
  check(log[0].include?('nil.downcase') && log[0].include?(File.basename(__FILE__)),
        "first-use line lacks the method or the caller: #{log[0]}")
  check(log[1].include?('nil.length') && log[2].include?('nil.+'), 'trace order')
  check(nil.split(',') == [], 'traced values changed')
end

scenario('trace_off_by_default') do
  ENV.delete('FGPLAY_NIL_STUBS_TRACE')
  log = install_log
  load SCRIPT
  log.clear
  nil.downcase
  nil.length
  check(log.empty?, "untraced calls logged: #{log.inspect}")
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
