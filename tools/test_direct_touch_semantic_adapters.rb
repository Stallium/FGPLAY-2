# Behaviour test: what a direct touch means in the certified Pokemon Realidea
# scenes, on sprites with viewports, zoom and clipping, in message windows,
# and next to the game's own mouse (CP-18, CP-22, CP-26, CP-37, CP-42,
# CP-51..CP-56).
#
# Loads scripts/postload/pokemon_input.rb against the simulated engine of
# input_layer_harness.rb with the Realidea profile, its environment
# confirmation and the engine's source markers. Everything is driven through
# Input.update, Input.trigger?, scene updates, window updates, message calls
# and Game_Mouse#click?. No RGSS engine, real game or save is involved.
#
#   ruby tools/test_direct_touch_semantic_adapters.rb [postload.rb]

load File.join(File.dirname(__FILE__), 'input_layer_harness.rb')

h = InputLayerHarness
h.postload = ARGV[0] if ARGV[0]
h.realidea_launch
h.define_input
h.define_essentials_window
h.define_realidea_markers
h.define_realidea_scenes
$mouse = Game_Mouse.new

def pbMessageDisplay(window, text)
  $semantic_private_answer = Input.trigger?(Input::C)
end

def Kernel.pbMessageDisplay(window, text)
  $semantic_kernel_answer = Input.trigger?(Input::C)
end

h.load_layer
h.check(!h.logged?('realidea touch adapters installed'),
        'all four Realidea adapters must install: ' + h.logs.inspect)

def confirmed?
  Input.trigger?(Input::C)
end

#--- load screen panels (CP-51 a) ------------------------------------------------
load_scene = PokemonLoadScene.new
h.tap('load-1', 100, 270)
h.check(load_scene.pbUpdate == :load_updated, 'scene result must be kept')
panels = load_scene.sprites
h.check(panels['cmdwindow'].index == 1, 'panel 1 must move the hidden command index')
h.check(panels['panel1'].selected && !panels['panel0'].selected,
        'panel 1 must be marked and panel 0 unmarked')
h.check(panels['panel0'].refreshes > 0 && panels['panel1'].refreshes > 0,
        'both panels must be redrawn')
h.check(confirmed?, 'a panel tap must confirm')

# A non-continue panel only occupies 46 pixels of its 222 pixel bitmap.
h.tap('load-short', 100, 310)
load_scene.pbUpdate
h.check(!confirmed?, 'a tap below a short panel must not confirm')

#--- modular pause menu (CP-51 b) ------------------------------------------------
menu = PokemonMenu_Scene.new
h.tap('104', 350, 130)
h.check(menu.update == :menu_updated, 'menu result must be kept')
h.check(menu.index == 1 && $PokemonTemp.menuLastChoice == 1,
        'the touched entry must become the menu choice')
h.check(confirmed?, 'a menu tap must confirm')

#--- bag pocket arrows (CP-51 c) -------------------------------------------------
bag = PokemonBag_Scene.new
h.tap('bag-right', 170, 88)
h.check(bag.update == :bag_updated, 'bag result must be kept')
h.check(Input.trigger?(Input::RIGHT), 'the right arrow must turn the pocket')
h.check(!confirmed?, 'a pocket arrow must never confirm')
h.tap('bag-left', 10, 88)
bag.update
h.check(Input.trigger?(Input::LEFT) && !confirmed?, 'the left arrow turns back')
bag.sprites['itemwindow'].active = false
h.tap('bag-inactive', 170, 88)
bag.update
h.check(!Input.trigger?(Input::RIGHT), 'arrows only work while the list is active')

#--- sprite geometry through the menu (CP-37) ------------------------------------
probe = PokemonMenu_Scene.new
probe.entries = [:only]
sprite = HarnessSprite.new(200, 100, 50, 40, h.viewport(20, 30, 5, 7))
sprite.ox = 10
sprite.oy = 5
sprite.zoom_x = 2.0
sprite.zoom_y = 1.5
probe.sprites = { '0' => sprite }

geometry_hits = lambda do |x, y|
  probe.index = 99
  h.tap('geometry', x, y)
  probe.update
  probe.index == 0 && confirmed?
end

# Expected box [195, 115.5, 100, 60]: left/top inclusive, right/bottom not.
[[195, 116], [294, 175], [245, 150]].each do |x, y|
  h.check(geometry_hits.call(x, y), 'inside the zoomed sprite: ' + [x, y].inspect)
end
[[194, 150], [295, 150], [245, 115], [245, 176]].each do |x, y|
  h.check(!geometry_hits.call(x, y), 'outside the zoomed sprite: ' + [x, y].inspect)
end
sprite.angle = 12
h.check(!geometry_hits.call(245, 150), 'a rotated sprite must fail closed')
sprite.angle = 360
h.check(geometry_hits.call(245, 150), 'a full turn counts as unrotated')
sprite.angle = 0
sprite.src_rect = Rect.new(0, 0, 0, 0)
h.check(!geometry_hits.call(245, 150), 'an empty src_rect must fail closed')

clip_port = h.viewport(20, 30, 0, 0, 50, 50)
probe.sprites = { '0' => HarnessSprite.new(30, 10, 50, 40, clip_port) }
# Visible part [50, 40, 20, 40].
h.check(geometry_hits.call(50, 40) && geometry_hits.call(69, 79),
        'the visible part of a clipped sprite is touchable')
h.check(!geometry_hits.call(70, 50) && !geometry_hits.call(60, 80),
        'the clipped part is not touchable')
clip_port.visible = false
h.check(!geometry_hits.call(60, 50), 'a hidden viewport must fail closed')
clip_port.visible = true
clip_port.rect.width = 0
h.check(!geometry_hits.call(60, 50), 'an empty viewport must fail closed')
clip_port.rect.width = 50
clip_port.disposed = true
h.check(!geometry_hits.call(60, 50), 'a disposed viewport must fail closed')

#--- message windows (CP-42) -------------------------------------------------------
message_window = HarnessSprite.new(0, 288, 512, 96)
h.tap('109', 80, 330)
$semantic_private_answer = nil
pbMessageDisplay(message_window, 'text')
h.check($semantic_private_answer == true, 'a private message must advance by touch')
h.check(Object.private_method_defined?(:pbMessageDisplay),
        'the top-level message method must stay private')
h.tap('116', 80, 330)
Kernel.pbMessageDisplay(message_window, 'text')
h.check($semantic_kernel_answer == true, 'Kernel.pbMessageDisplay must advance by touch')

#--- the game's own mouse (CP-18, CP-52..CP-56) ------------------------------------
selectable = SpriteWindow_Selectable.new
selectable.viewport = h.viewport(20, 30, 5, 7)
target = Object.new

# Mouse first: the mouse owns the tap, the list must not confirm too.
selectable.index = 0
h.tap('106', 145, 128)
$mouse.result = true
h.check($mouse.click?(target), 'the mouse click must be delivered')
selectable.update
h.check(selectable.index == 0 && !confirmed?, 'mouse-first tap was used twice')

# List first: its pending confirmation is withdrawn for the mouse click.
h.tap('107', 145, 128)
selectable.update
h.check($mouse.click?(target), 'the late mouse click must be delivered')
h.check(!confirmed?, 'the pending confirmation must be withdrawn')

# A false click is no claim: the list still confirms.
selectable.index = 0
h.tap('111', 145, 128)
$mouse.result = false
h.check(!$mouse.click?(target), 'fixture click unexpectedly true')
selectable.update
h.check(selectable.index == 1 && confirmed?, 'a false click must not take the tap')

# One frame later the delivered tap silences the mouse's own click.
h.frame([])
$mouse.result = true
h.check(!$mouse.click?(target), 'a delivered tap was repeated by the mouse')
h.check($mouse.click?(target, 1), 'right button clicks are never matched')
$mouse.over = false
h.check($mouse.click?(target), 'clicks on another object are never matched')
$mouse.over = true

# A click somewhere else is not the touch.
$mouse.x = 300
$mouse.y = 300
h.check($mouse.click?(target), 'a click elsewhere must not be suppressed')
$mouse.x = 145
$mouse.y = 128

# Two frames later the tap is forgotten.
h.frame([])
h.check($mouse.click?(target), 'a tap two frames old must not suppress clicks')

# Once the newest tap is the mouse's, older taps are never consulted.
h.tap('113', 145, 128)
h.check($mouse.click?(target), 'the new mouse tap must be delivered')
h.check($mouse.click?(target), 'a mouse-owned tap must not look further back')
h.check(h.logged?('sequence=113', 'adapter=realidea_game_mouse'),
        'mouse claims must be logged')

#--- diagnostics (CP-22, CP-26) ------------------------------------------------------
h.frame([[0, 20, 20, 20, 20, '108', false], [3, 20, 20, 20, 20, '108', false]])
selectable.update
h.check(!confirmed?, 'a cancelled sequence must not confirm')
h.check(h.logged?('sequence=108', 'phase=cancelled'), 'cancellation must be logged')
h.check(h.logged?('sequence=104', 'adapter=realidea_modular_menu'),
        'adapter claims must be logged with their sequence')
h.check(h.logged?('sequence=load-short', 'adapter=none'),
        'unclaimed taps must be logged')

h.pass('direct touch semantic adapters')
