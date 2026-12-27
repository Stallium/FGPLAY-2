# pokemon_compat.rb
# Compatibility patches for Pokemon Essentials / Pokemon fangames.
# Separated from platform_compat.rb to keep engine-generic code clean.

mobile_preload_profile = begin
  # platform_compat.rb resolves this before mkxp_wrap.rb defines MKXP.
  managed_dir = defined?(FGPLAY_MANAGED_DIR) ? FGPLAY_MANAGED_DIR : ''
  if !managed_dir.empty?
    path = File.join(managed_dir, '.certified-profile')
    File.exist?(path) ? File.read(path).to_s.strip : ''
  else
    ''
  end
rescue StandardError
  ''
end

# Realidea and Reminiscencia protect their mkxp-compatible paths behind
# `$MKXP`. Establish the feature flag before either script set is evaluated.
if ['pokemon_realidea', 'pokemon_reminiscencia'].include?(mobile_preload_profile)
  $MKXP = true
end

# --- Native framebuffer snapshot preservation ---
# Older Essentials distributions such as Pokemon Titan replace
# `Graphics.snap_to_bitmap` with a Windows-only rubyscreen.dll bridge. The
# replacement returns nil when the DLL is unavailable and Titan later clones
# that nil value in PokemonField's wave/radial-blur transition. Keep a bound
# handle to the engine implementation before any game script can overwrite it.
# The profile-scoped postload restores the public method only for affected
# games; the private bridge also gives the generic Pokemon graphics aliases a
# stable target which cannot recurse through a later Ruby override.
if defined?(Graphics) && Graphics.respond_to?(:snap_to_bitmap)
  Graphics.instance_eval do
    @__mkxp_native_snap_to_bitmap = method(:snap_to_bitmap)

    def __mkxp_native_snap_to_bitmap(*args)
      native = instance_variable_get(:@__mkxp_native_snap_to_bitmap)
      native.call(*args) if native
    end
  end
end

# --- Pokemon Essentials text-entry path ---
# Pokemon Essentials fan games that consult this top-level constant
# (older Essentials builds, Uranium, Reborn, others) pick the
# on-screen character grid instead of the physical-keyboard variant
# when it is false. Stock Essentials doesn't reference it - games
# with a mobile build do - but it's the cheapest nudge into the
# touch-friendly scene that doesn't require modifying the game's
# `PokemonEntryScene` itself.
#
# Set here at preload so class bodies evaluating `USEKEYBOARD =
# USEKEYBOARDTEXTENTRY` during script load see `false`. Some fan
# games (Uranium) re-assign the constant from their own Settings
# script, so pokemon_input.rb re-applies the override in postload
# to win that race before `pbEnterText` ever runs.
USEKEYBOARDTEXTENTRY = false unless defined?(USEKEYBOARDTEXTENTRY)

# Tells the postloads that this is an Essentials profile. The game's own
# PokemonSystem cannot say it for them: a folder-based script loader defines
# it later, and creating it here would take away the superclass a fork gives it.
FGPLAY_ESSENTIALS_PROFILE = true unless defined?(FGPLAY_ESSENTIALS_PROFILE)

# --- Uranium hard-reset prevention ---
# Pokemon Uranium checks $game_exists on startup and calls
# system('Uranium') + exit to relaunch itself. On iOS, system() is
# neutralized (see platform_compat.rb), but we also clear the flag so the
# hard-reset code path is never reached.
$game_exists = nil

# --- FmodEx routing to native Audio ---
# Pokemon fan games (Uranium, Vinemon Sauce Edition, others) ship
# scripts that load `RGSS FmodEx.dll` and redefine `Audio.bgm_play`
# / `Audio.bgs_play` / `Audio.me_play` to dispatch through
# `::FmodEx`. On iOS the DLL can't be loaded, so without
# intervention `::FmodEx` resolves to `IOS::NullStub` (via our
# `const_missing` hook) and every audio call lands in
# `method_missing` and drops the sound on the floor.
#
# Strategy: define a real `::FmodEx` module here that satisfies the
# game scripts' API surface (init / bgm_play / bgs_play / me_play /
# se_play / fade / stop, plus the playback handle's
# `set_position` / `get_position` / `set_loop_points`) by
# forwarding to the engine's native `Audio` module. Snapshotting
# the native methods now (preload runs before any game script
# touches `Audio`) means later script overrides that route
# through `::FmodEx` end up calling back into the engine's native
# OpenAL-Soft path - audio plays.
#
# Replaces the older Uranium-specific `@bgm_play = true` hack
# (which short-circuited Uranium's `unless @bgm_play` block but
# didn't help games like Vinemon whose audio override has no
# similar guard). One mechanism, fewer game-specific scopes.
if defined?(Audio) && Audio.is_a?(Module)
  # Snapshot native Audio methods before any game script can
  # rebind them. Stored as module instance variables on Audio.
  Audio.instance_eval do
    @__mkxp_native_bgm_play  = method(:bgm_play)  if respond_to?(:bgm_play)
    @__mkxp_native_bgm_fade  = method(:bgm_fade)  if respond_to?(:bgm_fade)
    @__mkxp_native_bgm_stop  = method(:bgm_stop)  if respond_to?(:bgm_stop)
    @__mkxp_native_bgs_play  = method(:bgs_play)  if respond_to?(:bgs_play)
    @__mkxp_native_bgs_fade  = method(:bgs_fade)  if respond_to?(:bgs_fade)
    @__mkxp_native_bgs_stop  = method(:bgs_stop)  if respond_to?(:bgs_stop)
    @__mkxp_native_me_play   = method(:me_play)   if respond_to?(:me_play)
    @__mkxp_native_me_fade   = method(:me_fade)   if respond_to?(:me_fade)
    @__mkxp_native_me_stop   = method(:me_stop)   if respond_to?(:me_stop)
    @__mkxp_native_se_play   = method(:se_play)   if respond_to?(:se_play)
    @__mkxp_native_se_stop   = method(:se_stop)   if respond_to?(:se_stop)
  end

  # Helper: best-effort call of the saved native method. If the
  # snapshot is missing (engine didn't expose that method) silently
  # no-op so the game keeps running rather than raising.
  def Audio.__mkxp_native_call(ivar, *args)
    m = instance_variable_get(ivar)
    m.call(*args) if m
  end

  def Audio.__mkxp_restore_native_methods!
    mappings = {
      :bgm_play => :@__mkxp_native_bgm_play, :bgm_fade => :@__mkxp_native_bgm_fade,
      :bgm_stop => :@__mkxp_native_bgm_stop, :bgs_play => :@__mkxp_native_bgs_play,
      :bgs_fade => :@__mkxp_native_bgs_fade, :bgs_stop => :@__mkxp_native_bgs_stop,
      :me_play => :@__mkxp_native_me_play, :me_fade => :@__mkxp_native_me_fade,
      :me_stop => :@__mkxp_native_me_stop, :se_play => :@__mkxp_native_se_play,
      :se_stop => :@__mkxp_native_se_stop
    }
    singleton = class << self; self; end
    mappings.each do |name, ivar|
      next unless instance_variable_get(ivar)
      singleton.send(:define_method, name) do |*args|
        Audio.__mkxp_native_call(ivar, *args)
      end
    end
    true
  end
end

# Playback handle returned by `FmodEx.bgm_play` / etc. The actual
# native audio is fire-and-forget on the Audio module (no real
# handle), so this is mostly a duck-typed shell that satisfies the
# small set of methods game scripts call on the returned value.
# Position queries fall through to the matching native getter
# where one exists; loop-point setters are no-ops (most games
# don't depend on Ruby-level loop tables - mkxp-z honors Ogg
# `LOOPSTART`/`LOOPLENGTH` tags via its native loader).
class FmodExHandle
  def initialize(kind)
    @kind = kind
  end

  # rubocop:disable Naming/AccessorMethodName -- mirrors FmodEx
  # playback-handle API (`set_position` / `get_position`) that
  # game scripts call by exact name.
  def set_position(_pos); end

  def get_position
    if Audio.respond_to?(:bgm_position)
      begin
        Audio.bgm_position
      rescue StandardError
        0
      end
    else
      0
    end
  end
  # rubocop:enable Naming/AccessorMethodName

  def set_loop_points(*_args); end

  def stop
    case @kind
    when :bgm then Audio.__mkxp_native_call(:@__mkxp_native_bgm_stop)
    when :bgs then Audio.__mkxp_native_call(:@__mkxp_native_bgs_stop)
    when :me  then Audio.__mkxp_native_call(:@__mkxp_native_me_stop)
    when :se  then Audio.__mkxp_native_call(:@__mkxp_native_se_stop)
    end
  end
end

module FmodEx
  module_function

  # No-op init handshake. Some scripts call `FmodEx.init(channels)`
  # to set up a software channel pool; we ignore it because the
  # underlying engine handles channel allocation itself.
  def init(*_args); end

  # BGM
  def bgm_play(filename, volume = 100, pitch = 100, position = 0)
    # Game scripts pass either a bare basename ("Audio/BGM/foo")
    # or a full path. mkxp-z's Audio.bgm_play accepts both. Our
    # 4-arg native form takes a position (microseconds) where
    # supported; fall back to 3-arg if the engine doesn't accept
    # it (older RGSS1 builds).
    begin
      Audio.__mkxp_native_call(:@__mkxp_native_bgm_play, filename, volume, pitch, position)
    rescue StandardError
      Audio.__mkxp_native_call(
        :@__mkxp_native_bgm_play, filename, volume, pitch
      )
    end
    FmodExHandle.new(:bgm)
  end

  def bgm_fade(ms)
    Audio.__mkxp_native_call(:@__mkxp_native_bgm_fade, ms)
  end

  def bgm_stop
    Audio.__mkxp_native_call(:@__mkxp_native_bgm_stop)
  end

  # BGS
  def bgs_play(filename, volume = 100, pitch = 100)
    Audio.__mkxp_native_call(:@__mkxp_native_bgs_play, filename, volume, pitch)
    FmodExHandle.new(:bgs)
  end

  def bgs_fade(ms)
    Audio.__mkxp_native_call(:@__mkxp_native_bgs_fade, ms)
  end

  def bgs_stop
    Audio.__mkxp_native_call(:@__mkxp_native_bgs_stop)
  end

  # ME (music effect - one-shot, plays over BGM)
  def me_play(filename, volume = 100, pitch = 100)
    Audio.__mkxp_native_call(:@__mkxp_native_me_play, filename, volume, pitch)
    FmodExHandle.new(:me)
  end

  def me_fade(ms)
    Audio.__mkxp_native_call(:@__mkxp_native_me_fade, ms)
  end

  def me_stop
    Audio.__mkxp_native_call(:@__mkxp_native_me_stop)
  end

  # SE
  def se_play(filename, volume = 100, pitch = 100)
    Audio.__mkxp_native_call(:@__mkxp_native_se_play, filename, volume, pitch)
    FmodExHandle.new(:se)
  end

  def se_stop
    Audio.__mkxp_native_call(:@__mkxp_native_se_stop)
  end
end

# --- Disposed RGSS object safety patches ---
# Pokemon Essentials scripts (e.g. Mouse Input, pokemonLoadPanel)
# access properties on disposed Sprites/Windows/Viewports between
# frames. Some custom classes report disposed?=false but their
# internal native C++ object is already freed, raising RGSSError.
#
# We wrap property accessors to return safe defaults instead of
# crashing. Two constraints:
#   - The alias is idempotent (only captures the original method
#     if no `_mkxp_orig_<meth>` already exists), guarding against
#     repeated invocations.
#   - The wrapper `define_method` runs after the engine's binding
#     init, which would otherwise overwrite our wrapper with the
#     native C method.
def _mkxp_install_disposed_safe_wrapper(klass, meth, default)
  return unless klass.method_defined?(meth)

  orig = :"_mkxp_orig_#{meth}"
  unless klass.method_defined?(orig) || klass.private_method_defined?(orig)
    klass.send(:alias_method, orig, meth)
  end
  klass.send(:define_method, meth) do
    return default if disposed?

    begin
      send(orig)
    rescue RGSSError
      default
    end
  end
end

# rubocop:disable Style/SymbolArray -- `%i` does not parse on Ruby 1.8.
disposed_safe_zero = [:x, :y, :z, :ox, :oy, :width, :height,
                      :opacity, :back_opacity, :contents_opacity]
disposed_safe_false = [:visible]
# rubocop:enable Style/SymbolArray

[Sprite, Window, Viewport, Plane, Tilemap].each do |klass|
  disposed_safe_zero.each  { |m| _mkxp_install_disposed_safe_wrapper(klass, m, 0)     }
  disposed_safe_false.each { |m| _mkxp_install_disposed_safe_wrapper(klass, m, false) }
end

# --- Null mouse shim ---
# Pokemon Essentials games set $mouse = Game_Mouse.new. The MkxpNullMouse
# class absorbs any method call, returning false/0/nil; some PE forks
# poll $mouse before they instantiate Game_Mouse, so a non-nil default
# avoids NoMethodError on the very first frame.
class MkxpNullMouse
  # rubocop:disable Naming/PredicateMethod -- mocks Pokemon
  # Essentials' `Game_Mouse#method_missing` contract; the Ruby
  # method-missing protocol uses this exact name (no `?`).
  def method_missing(*_args)
    false
  end
  # rubocop:enable Naming/PredicateMethod

  def respond_to_missing?(*_args)
    true
  end

  def x
    0
  end

  def y
    0
  end
end

# --- Between-session reset hook ---
# The C side invokes each Proc in $__mkxp_reset_hooks right before
# a new game session's scripts run. Use this to scrub Pokemon-specific
# state that would otherwise bleed from the previous session.
#
# Default $mouse to a null shim so PE forks that poll the global
# before Game_Mouse.new runs don't NoMethodError on the first frame.
$mouse = MkxpNullMouse.new
