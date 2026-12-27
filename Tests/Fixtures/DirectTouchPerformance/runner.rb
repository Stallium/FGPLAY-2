# Isolated cost fixture for the direct-touch layer (pokemon_input.rb).
# No game scripts, RGSS runtime or app: the postload runs against the
# simulated engine of ThirdParty/mkxp-z-apple-mobile/tools/input_layer_harness.rb
# and is driven only through Input.update, Input.trigger?, window updates and
# a message call, like a game would.
#
#   ruby runner.rb POSTLOAD MODE ITERATIONS HARNESS
#
# MODE: semantics (one-off behaviour checks), idle, windows or message.
# Prints one "METRIC key=value ..." line for the cost modes.
postload, mode, count, harness = ARGV
count = count.to_i
load harness

def assert_perf(value, text)
  abort('FAIL ' + text) unless value
end

h = InputLayerHarness
h.postload = postload
h.define_mkxp('pokemon_z')
$PokemonSystem = Object.new
h.define_input
h.define_essentials_window

# Ten list windows whose visibility reader counts how often it is asked.
class PerformanceWindow < SpriteWindow_Selectable
  def visible
    @reads = (@reads || 0) + 1
    true
  end

  def reads
    @reads || 0
  end
end

def pbMessageDisplay(window, text)
  yield if block_given?
end

h.load_layer
h.trace = false
windows = Array.new(10) { PerformanceWindow.new }
message = windows.first
confirm = Input::C

if mode == 'semantics'
  windows.first.z = 1 # the other nine share a layer below it
  h.frame([])
  windows.each { |window| window.update }
  pbMessageDisplay(message, 'idle') { Input.trigger?(confirm) }
  assert_perf(windows.all? { |window| window.reads == 0 },
              'idle frames must not read window visibility')
  h.tap('consume', 145, 105)
  windows.first.update
  assert_perf(Input.trigger?(confirm), 'a tap must confirm')
  assert_perf(!Input.trigger?(confirm), 'a tap must confirm only once')
  broken = Object.new
  def broken.length
    7
  end

  def broken.[](index)
    raise 'bad row'
  end
  h.frame(h.touch_rows('broken', 145, 105) + [broken])
  windows.first.update
  assert_perf(!Input.trigger?(confirm), 'an unreadable batch must fail closed')
  h.load_layer
  h.tap('reload', 145, 105)
  windows.first.update
  assert_perf(Input.trigger?(confirm) && !Input.trigger?(confirm),
              'a second evaluation must not double the adapters')
  puts 'PASS extra_semantics'
  exit
end

empty = []
step = if mode == 'idle'
         proc { h.rows = empty; Input.update }
       elsif mode == 'windows'
         proc do
           h.rows = empty
           Input.update
           windows.each { |window| window.update }
         end
       elsif mode == 'message'
         proc do
           h.rows = empty
           Input.update
           pbMessageDisplay(message, 'text') { 5.times { Input.trigger?(confirm) } }
         end
       else
         abort('unknown scenario ' + mode.to_s)
       end

2000.times { step.call }
GC.start
stat0 = GC.respond_to?(:stat) ? GC.stat : nil
gc0 = GC.respond_to?(:count) ? GC.count : nil
t0 = Process.times
wall0 = Time.now
count.times { step.call }
wall = Time.now - wall0
t1 = Process.times
stat1 = GC.respond_to?(:stat) ? GC.stat : nil
gc1 = GC.respond_to?(:count) ? GC.count : nil
alloc = if stat0 && stat0[:total_allocated_objects] && stat1[:total_allocated_objects]
          stat1[:total_allocated_objects] - stat0[:total_allocated_objects]
        else
          -1
        end
malloc_delta = if stat0 && stat0[:malloc_increase_bytes] && stat1[:malloc_increase_bytes]
                 stat1[:malloc_increase_bytes] - stat0[:malloc_increase_bytes]
               else
                 -1
               end
assert_perf(windows.all? { |window| window.reads == 0 },
            'idle frames must not read window visibility')
puts 'METRIC version=' + RUBY_VERSION + ' mode=' + mode + ' iterations=' +
     count.to_s + ' wall=' + wall.to_s + ' cpu=' +
     ((t1.utime - t0.utime) + (t1.stime - t0.stime)).to_s +
     ' allocated_objects=' + alloc.to_s + ' gc_count=' +
     (gc0 && gc1 ? gc1 - gc0 : -1).to_s + ' malloc_net_delta_bytes=' +
     malloc_delta.to_s
