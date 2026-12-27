# encoding: UTF-8
# Minimal synthetic contract only; no game source or native/UI execution.
source, scenario = ARGV
raise 'usage: cases.rb PRELOAD SCENARIO' unless source && scenario
$assertions = 0
$joiplay = true

def check(value, message)
  $assertions += 1
  raise message unless value
end

module System
  class << self
    attr_accessor :fixture_platform
    def platform; @fixture_platform || 'iOS'; end
  end
end

if scenario == 'no-input'
  load source
  check(!defined?(Input), 'preload introduced an Input module without native API')
  puts "PASS key-contract/#{scenario} assertions=#{$assertions} ruby=#{RUBY_VERSION}"
  exit
end

module Input
  class << self
    attr_reader :writes, :text_input
    attr_accessor :keys
    def text_input=(value)
      @writes ||= []
      @writes << value
      @text_input = value
    end
    def triggerex?(value); !!(@keys || {})[value]; end
  end
end

# The loader declares game constants after the native preload was executed.
load source
check(!Input.const_defined?(:KEY_RETURN), 'preload created late game constants')
if scenario == 'no-constants'
  Input.text_input = true
  check(!Input.const_defined?(:KEY_BACKSPACE), 'missing contract was invented')
  check(Input.writes == [true], 'native intent was not forwarded once')
else
  values = scenario == 'native' ? [13, 27, 8] : [66, 111, 4]
  names = [:KEY_RETURN, :KEY_ESCAPE, :KEY_BACKSPACE]
  names.zip(values).each { |name, value| Input.const_set(name, value) }
  if scenario == 'unknown'
    Input.send(:remove_const, :KEY_RETURN)
    Input.const_set(:KEY_RETURN, 99)
    values[0] = 99
  elsif scenario == 'partial'
    Input.send(:remove_const, :KEY_ESCAPE)
  elsif scenario == 'mac'
    System.fixture_platform = 'macOS'
  elsif scenario == 'android'
    System.fixture_platform = 'Android'
  elsif scenario == 'non-joiplay'
    $joiplay = false
  elsif scenario == 'reload'
    load source
  end
  expected = ['late', 'closing-first', 'reload', 'numeric-scope'].include?(scenario) ? [13, 27, 8] : values
  if scenario == 'closing-first'
    Input.text_input = false
    check(names.map { |name| Input.const_get(name) } == values, 'close mutated late constants')
  end
  Input.text_input = true
  if scenario == 'partial'
    check(!Input.const_defined?(:KEY_ESCAPE), 'partial contract acquired an invented constant')
    check(Input::KEY_RETURN == 66 && Input::KEY_BACKSPACE == 4, 'partial contract was normalized')
  else
    check(names.map { |name| Input.const_get(name) } == expected, 'incorrect normalization scope')
  end
  if scenario == 'numeric-scope'
    Input.keys = {4 => true, 66 => true, 111 => true}
    check([4, 66, 111].all? { |key| Input.triggerex?(key) }, 'arbitrary integers were remapped globally')
    check([8, 13, 27].all? { |key| !Input.triggerex?(key) }, 'Android integers became Win32 events outside constants')
  end
  Input.text_input = false
  Input.text_input = true
  expected_writes = scenario == 'closing-first' ? [false, true, false, true] : [true, false, true]
  check(Input.writes == expected_writes, 'reopen/reload duplicated native callbacks')
end
puts "PASS key-contract/#{scenario} assertions=#{$assertions} ruby=#{RUBY_VERSION}"
