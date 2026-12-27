# frozen_string_literal: true

ROOT = File.expand_path('..', __dir__)
POSTLOAD = File.join(ROOT, 'scripts', 'postload', 'realidea_legacy_proc_return.rb')
BOOTSTRAP = File.join(ROOT, 'binding', 'script-bootstrap.cpp')
BINDING = File.join(ROOT, 'binding', 'binding-mri.cpp')

def require_condition(condition, message)
  raise message unless condition
end

class Event
  def initialize
    @callbacks = []
  end

  def add(callback)
    @callbacks << callback
  end
end

class HandlerHash
  def initialize(handler)
    @handler = handler
  end

  def [](symbol)
    @handler
  end

  def fromSymbol(symbol)
    symbol
  end
end

module EncounterModifier
  @@procs = []
  @@procsEnd = []

  def self.register(callback)
    @@procs << callback
  end

  def self.registerEncounterEnd(callback)
    @@procsEnd << callback
  end
end

def legacy_return_proc(value, accepts_argument = false)
  source = if accepts_argument
             "proc { |_| return #{value} }"
           else
             "proc { return #{value} }"
           end
  eval(source)
end

def legacy_break_proc
  eval('proc { break 7 }')
end

ENV['MKXPZ_CERTIFIED_RUNTIME_PROFILE'] = 'pokemon_realidea'
load POSTLOAD

event = Event.new
event.add(legacy_return_proc(11, true))
event_continued = false
event.add(proc { |_sender, _arguments| event_continued = true })
event.trigger(:sender, :payload)
require_condition(event_continued, 'Event#trigger stopped after a legacy return')

trigger2_continued = false
event2 = Event.new
event2.add(legacy_return_proc(12, true))
event2.add(proc { |_sender| trigger2_continued = true })
event2.trigger2(:sender)
require_condition(trigger2_continued, 'Event#trigger2 stopped after a legacy return')

handler_result = HandlerHash.new(legacy_return_proc(42, true)).trigger(:CUT, :actor)
require_condition(handler_result == 42, 'HandlerHash lost LocalJumpError#exit_value')

EncounterModifier.register(legacy_return_proc(20, true))
EncounterModifier.register(proc { |encounter| encounter + 1 })
require_condition(
  EncounterModifier.trigger(5) == 21,
  'EncounterModifier lost the recovered callback result'
)

encounter_end_continued = false
EncounterModifier.registerEncounterEnd(legacy_return_proc(30))
EncounterModifier.registerEncounterEnd(proc { encounter_end_continued = true })
EncounterModifier.triggerEncounterEnd
require_condition(
  encounter_end_continued,
  'EncounterModifier end chain stopped after a legacy return'
)

begin
  RPGMRRealideaLegacyProcReturnDispatch.call(legacy_break_proc)
rescue LocalJumpError => error
  require_condition(error.reason == :break, 'wrong LocalJumpError was re-raised')
else
  raise 'non-return LocalJumpError was swallowed'
end

bootstrap = File.read(BOOTSTRAP)
binding = File.read(BINDING)
require_condition(
  bootstrap.include?('"realidea_legacy_proc_return"'),
  'engine bootstrap does not load the Realidea dispatch postload'
)
require_condition(
  binding.include?('"realidea_legacy_proc_return_dispatch_v1;"'),
  'native manifest omits the Realidea dispatch capability'
)

puts 'OK: test_realidea_legacy_proc_return.rb passed'
