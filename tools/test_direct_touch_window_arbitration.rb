# Behaviour test: which window answers a direct touch, and how the touch
# adapter coexists with games' own update overrides (CP-31..CP-35, CP-40,
# CP-41, CP-43).
#
# Loads scripts/postload/pokemon_input.rb against the simulated engine of
# input_layer_harness.rb and drives it only through what a game sees:
# Input.update, Input.trigger?, window.update and pbMessageDisplay.
# No RGSS engine, real game, save or library is involved.
#
#   ruby tools/test_direct_touch_window_arbitration.rb [postload.rb]
#
# Legacy Ruby compatible (engine 1.8.7 and 3.1 validators, host Ruby).

load File.join(File.dirname(__FILE__), 'input_layer_harness.rb')

h = InputLayerHarness
h.postload = ARGV[0] if ARGV[0]
h.define_mkxp('pokemon_z')
$PokemonSystem = Object.new
h.define_input
h.define_essentials_window

# Game subclasses loaded before the postload, each with a different update.
class ArbitrationInherited < SpriteWindow_Selectable; end

class ArbitrationOwnUpdate < SpriteWindow_Selectable
  def update
    @updates += 1
    :own_result
  end
end

class ArbitrationCallsSuper < SpriteWindow_Selectable
  def update(*arguments, &block)
    @own_updates = (@own_updates || 0) + 1
    super(*arguments, &block)
  end
end

class ArbitrationNestedSuper < ArbitrationCallsSuper
  def update(*arguments, &block)
    super(*arguments, &block)
  end
end

class ArbitrationRaising < SpriteWindow_Selectable
  attr_accessor :raise_now

  def update
    raise 'fixture error' if @raise_now
    :recovered
  end
end

def pbMessageDisplay(window, text)
  $arbitration_background.update if $arbitration_background
  $arbitration_first = Input.trigger?(Input::C)
  $arbitration_second = Input.trigger?(Input::C)
end

h.load_layer

def confirmed_once?
  Input.trigger?(Input::C) && !Input.trigger?(Input::C)
end

lower = SpriteWindow_Selectable.new
upper = SpriteWindow_Selectable.new
lower.z = 1
upper.z = 100

# The upper window wins whatever order the scene updates them in.
[[lower, upper], [upper, lower]].each_with_index do |order, n|
  lower.index = 0
  upper.index = 0
  h.tap('overlap-' + n.to_s, 145, 105)
  order.each { |window| window.update }
  h.check(lower.index == 0 && upper.index == 1,
          'upper layer must win in update order ' + n.to_s)
  h.check(confirmed_once?, 'upper layer confirms exactly once')
end

# Viewport order outranks the window's own z.
lower.viewport.z = 10
upper.viewport.z = 1
h.tap('viewport-layer', 145, 105)
upper.update
lower.update
h.check(lower.index == 1 && confirmed_once?, 'viewport z must precede window z')
lower.viewport.z = 0
upper.viewport.z = 0

# Windows that cannot react never shield the ones below them.
[:inactive, :hidden, :disposed, :clipped, :closed].each do |state|
  upper.active = state != :inactive
  upper.visible = state != :hidden
  upper.disposed = state == :disposed
  upper.viewport.rect.width = state == :clipped ? 50 : 512
  upper.openness = state == :closed ? 0 : 255
  lower.index = 0
  h.tap('exclude-' + state.to_s, 145, 105)
  upper.update
  lower.update
  h.check(lower.index == 1 && confirmed_once?,
          state.to_s + ' upper window must not block the lower one')
end
upper.active = true
upper.visible = true
upper.disposed = false
upper.viewport.rect.width = 512
upper.openness = 255

# Two windows on the same layer: nobody guesses.
upper.z = lower.z
lower.index = 0
upper.index = 0
h.tap('ambiguous', 145, 105)
lower.update
upper.update
h.check(lower.index == 0 && upper.index == 0 && !Input.trigger?(Input::C),
        'equal layers must fail closed instead of using update order')

# The border of a window on top still covers what lies below it.
upper.z = 100
upper.y = 95
h.tap('top-border', 145, 105)
lower.update
upper.update
h.check(lower.index == 0 && upper.index == 0 && !Input.trigger?(Input::C),
        'a top border must not click through to the lower window')
upper.y = 50

# While a message is shown, the list behind it does not react, and the
# message gets a single confirmation for a tap inside it.
$arbitration_background = lower
h.tap('modal', 145, 105)
pbMessageDisplay(upper, 'text')
h.check(lower.index == 0, 'an open message must block the background list')
h.check($arbitration_first == true && $arbitration_second == false,
        'the message must receive exactly one confirmation')
$arbitration_background = nil
lower.active = false
upper.active = false

# Game overrides of update: the original runs once, its result is kept and
# the touch confirms once, whether or not the override calls super.
[ArbitrationInherited, ArbitrationOwnUpdate, ArbitrationCallsSuper,
 ArbitrationNestedSuper].each do |klass|
  window = klass.new
  h.tap('override-' + klass.name, 145, 105)
  result = window.update
  h.check(window.index == 1 && confirmed_once?,
          klass.name + ' must confirm exactly once')
  h.check(window.updates == 1, klass.name + ' original must run once')
  expected = klass == ArbitrationOwnUpdate ? :own_result : :base_result
  h.check(result == expected, klass.name + ' must keep the original result')
  Fgp2InputLayer.register_selectable_class(klass)
  h.tap('again-' + klass.name, 145, 105)
  window.index = 0
  window.update
  h.check(window.updates == 2 && confirmed_once?,
          klass.name + ' registration must stay idempotent')
  window.active = false
end

with_super = ArbitrationCallsSuper.new
h.tap('arguments', 145, 105)
result = with_super.update(7, 9) do |arguments|
  arguments.inject(0) { |sum, item| sum + item }
end
h.check(result == 16 && with_super.updates == 1 && confirmed_once?,
        'a super chain must keep arguments, block and result')
with_super.active = false

raising = ArbitrationRaising.new
raising.raise_now = true
h.tap('exception', 145, 105)
h.check(h.raises? { raising.update }, 'the original exception must propagate')
h.check(!Input.trigger?(Input::C), 'a failed update must not confirm')
raising.raise_now = false
h.tap('after-exception', 145, 105)
h.check(raising.update == :recovered && confirmed_once?,
        'the window must work normally after an exception')
raising.active = false

# A scene class defined after the postload joins through the public entry.
late = Class.new(SpriteWindow_Selectable) do
  def update
    :late_result
  end
end
Fgp2InputLayer.register_selectable_class(late)
window = late.new
h.tap('late-registration', 145, 105)
h.check(window.update == :late_result && window.index == 1 && confirmed_once?,
        'a registered late class without super must confirm')

# Without touch rows nothing is ever confirmed.
window.index = 0
h.frame([])
window.update
h.check(window.index == 0 && !Input.trigger?(Input::C),
        'an empty batch must never confirm')

h.pass('window arbitration and update overrides')
