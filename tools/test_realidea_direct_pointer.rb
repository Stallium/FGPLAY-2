# Behaviour test: under the Realidea profile the game's own mouse
# (Game_Mouse, refreshed by $mouse.update) follows the engine snapshot, and
# the Win32 mouse codes reach the engine (CP-08, CP-09, CP-11).
#
# Loads scripts/postload/pokemon_input.rb against the simulated engine of
# input_layer_harness.rb; the profile file alone is enough here (no
# environment confirmation, no source markers).
#
#   ruby tools/test_realidea_direct_pointer.rb [postload.rb]

load File.join(File.dirname(__FILE__), 'input_layer_harness.rb')

h = InputLayerHarness
h.postload = ARGV[0] if ARGV[0]
h.define_mkxp('pokemon_realidea')
$PokemonSystem = Object.new
h.define_input

mouse = Object.new
def mouse.update
  InputLayerHarness.note(:mouse_update, nil)
end
$mouse = mouse
class << Input
  alias_method :update_mouse, :update

  def update
    $mouse.update if defined?($mouse) && $mouse
    update_mouse
  end
end

# Realidea's Ruby Input module polls Win32 for the left button (code 1).
[:engine_pressex?, :engine_triggerex?, :engine_repeatex?,
 :engine_releaseex?].each { |name| h.answers[name] = { 1 => true } }
h.answers[:engine_repeatcount] = { 1 => 7 }

h.load_layer
h.calls.clear
Input.update
order = h.calls.map { |call| call[0] }.select do |name|
  name == :engine_update || name == :mouse_update
end
h.check(order == [:engine_update, :mouse_update],
        'the game cursor must be refreshed after the snapshot: ' + order.inspect)
h.check(Input.pressex?(1), 'native mouse press must be bridged')
h.check(Input.triggerex?(1), 'native mouse trigger must be bridged')
h.check(Input.repeatex?(1), 'native mouse repeat must be bridged')
h.check(Input.releaseex?(1), 'native mouse release must be bridged')
h.check(Input.repeatcount(1) == 7, 'native mouse hold count must be bridged')
h.check(!Input.pressex?(2), 'other codes must keep the engine answer')

h.pass('realidea direct pointer')
