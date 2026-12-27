# frozen_string_literal: true

require 'open3'
require 'rbconfig'

root = File.expand_path('..', __dir__)
policy = File.join(root, 'scripts', 'preload', 'realidea_warning_policy.rb')

def assert(condition, message)
  raise message unless condition
end

source = <<~RUBY
  ENV['MKXPZ_CERTIFIED_RUNTIME_PROFILE'] = 'pokemon_realidea'
  module System
    def self.puts(value)
      STDOUT.puts(value)
    end
  end
  load #{policy.dump}
  Warning.warn("SpriteWindow:1: warning: already initialized constant Demo\\n")
  Warning.warn("SpriteWindow:2: warning: already initialized constant Demo\\n")
  Warning.warn("SpriteWindow:3: warning: already initialized constant Demo\\n")
  Warning.warn("unknown warning sentinel\\n")
  if Warning.method(:warn).parameters.any? { |kind, name|
       kind == :key && name == :category
     }
    Warning.warn("unknown keyword sentinel\\n", category: :deprecated)
  else
    Warning.warn("unknown keyword sentinel\\n")
  end
RUBY

stdout, stderr, status = Open3.capture3(RbConfig.ruby, '-e', source)
assert(status.success?, "Realidea warning policy subprocess failed: #{stderr}")
assert(
  stdout.include?('signature=constant_redefinition count=1'),
  'missing first grouped warning count'
)
assert(
  stdout.include?('signature=constant_redefinition count=2'),
  'missing power-of-two grouped warning count'
)
assert(
  stdout.include?('signature=constant_redefinition count=3 final=1'),
  'missing final grouped warning count'
)
assert(!stdout.include?('already initialized constant Demo'), 'known warning leaked')
assert(stderr.include?('unknown warning sentinel'), 'unknown warning was hidden')
assert(
  !stderr.include?('wrong number of arguments') && !stderr.include?('ArgumentError'),
  'Warning.warn keyword forwarding was broken'
)

other_profile_source = <<~RUBY
  ENV['MKXPZ_CERTIFIED_RUNTIME_PROFILE'] = 'pokemon_opalo'
  load #{policy.dump}
  Warning.warn("other profile warning sentinel\\n")
RUBY

other_stdout, other_stderr, other_status =
  Open3.capture3(RbConfig.ruby, '-e', other_profile_source)
assert(other_status.success?, "other-profile subprocess failed: #{other_stderr}")
assert(other_stdout.empty?, 'warning grouping activated for another profile')
assert(
  other_stderr.include?('other profile warning sentinel'),
  'another profile warning was hidden'
)

puts 'Realidea warning policy contract passed'
