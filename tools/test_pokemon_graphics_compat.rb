# Behaviour tests for scripts/postload/pokemon_graphics_compat.rb
# Ruby 1.8.7 syntax on purpose: the same file runs on 1.8.7, 1.9.3 and 3.1.
#
# The script is a required postload for certified profiles, so besides the
# behaviour it must load cleanly when engine or game classes are missing.
# Each scenario runs in its own interpreter, with an empty work folder that
# plays the role of MKXP.managed_config_dir:
#   ruby test_pokemon_graphics_compat.rb --list
#   ruby test_pokemon_graphics_compat.rb SCENARIO WORK_DIR
# Scripts/ios-engine/test-compat-stubs.py runs every scenario on every Ruby.
# Tests/Fixtures/Uranium/*.rb cover the same script from the game's side.

ENGINE_ROOT = File.expand_path('..', File.dirname(__FILE__))
SCRIPT = File.join(ENGINE_ROOT, 'scripts', 'postload', 'pokemon_graphics_compat.rb')
WORK = ARGV[1]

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

# Class and module bodies cannot appear inside a method, so the stand-ins
# are evaluated at top level.
def define(source)
  eval(source, TOPLEVEL_BINDING)
end

def work_path(*parts)
  raise 'a WORK_DIR argument is required' unless WORK
  File.join(WORK, *parts)
end

def write_file(path, text)
  File.open(path, 'w') { |file| file.write(text) }
end

def write_profile(text)
  write_file(work_path('.certified-profile'), text)
end

# Minimal engine: MKXP with a managed folder and a log, Graphics, Bitmap,
# Sprite and (as in the engine) a separate Plane class.
ENGINE = <<'RUBY'
module MKXP
  @log = []
  class << self
    attr_accessor :config_dir
    def managed_config_dir; config_dir; end
    def puts(text); @log << text.to_s; end
    def log; @log; end
  end
end

class Bitmap
  @made = 0
  @disposed = 0
  class << self
    attr_accessor :made, :disposed
  end
  attr_reader :width, :height, :path
  def initialize(path = nil)
    @width, @height, @path = 512, 384, path
    Bitmap.made += 1
  end
  def dispose
    @gone = true
    Bitmap.disposed += 1
  end
  def disposed?; @gone ? true : false; end
end

module Graphics
  @calls = []
  class << self
    attr_accessor :snapshot
    def calls; @calls; end
    def width; 512; end
    def height; 384; end
    def snap_to_bitmap; @snapshot; end
    def resize_screen(w, h); @calls << [:resize_screen, w, h]; [:resized, w, h]; end
    def play_movie(*args); @calls << [:play_movie] + args; [:played, args[0]]; end
  end
end

class Sprite
  attr_reader :bitmap, :assigned
  def bitmap=(value); @assigned = value; @bitmap = value; end
end

class Plane
  attr_reader :bitmap, :assigned
  def bitmap=(value); @assigned = value; @bitmap = value; end
end
RUBY

def engine
  define(ENGINE)
  MKXP.config_dir = WORK
end

# pokemon_compat keeps the engine's snapshot under this name.
def native_snapshot(result)
  $native_snapshot_args = []
  $native_snapshot_result = result
  define(<<-'RUBY')
    module Graphics
      def self.__mkxp_native_snap_to_bitmap(*args)
        $native_snapshot_args << args
        $native_snapshot_result
      end
    end
  RUBY
end

# A game script that swaps snap_to_bitmap for a DLL bridge answering nil.
def game_snapshot_returns_nil
  define("module Graphics; def self.snap_to_bitmap(*args); nil; end; end")
end

def counting_audio
  define(<<-'RUBY')
    module Audio
      @restored = 0
      def self.restored; @restored; end
      def self.__mkxp_restore_native_methods!; @restored += 1; true; end
    end
  RUBY
end

LEGACY = <<'RUBY'
class Module
  undef_method :prepend if method_defined?(:prepend) || private_method_defined?(:prepend)
  private :include
end
RUBY

# --- aliases (B-T1, B-T2, B-R6) ------------------------------------------------

scenario('aliases_without_profile') do
  engine
  load SCRIPT
  check(Graphics.poke_width == 512 && Graphics.poke_height == 384, 'poke dimensions')
  check(Graphics.poke_width(1, 2) == 512 && Graphics.poke_height(:x) == 384, 'extra arguments are dropped')
  check(Graphics.haveresizescreen == true, 'haveresizescreen')
  check(Graphics.poke_resize_screen(640, 480) == [:resized, 640, 480], 'poke_resize_screen value')
  check(Graphics.calls.last == [:resize_screen, 640, 480], 'resize_screen arguments')
  check(Graphics.zeus_play_movie('Movies/intro', true, false) == [:played, 'Movies/intro'], 'zeus value')
  check(Graphics.calls.last == [:play_movie, 'Movies/intro'], 'play_movie must get only the name')
  check(Graphics.zeus_play_movie('Movies/b') == [:played, 'Movies/b'], 'zeus with one argument')
  [:haveresizescreen, :poke_width, :poke_height, :poke_snap_to_bitmap,
   :mkxp_snap_to_bitmap, :poke_resize_screen, :zeus_play_movie].each do |name|
    check(Graphics.respond_to?(name), "Graphics.#{name} is not public")
  end
end

scenario('aliases_follow_engine_changes') do
  engine
  load SCRIPT
  define('module Graphics; def self.width; 640; end; def self.height; 480; end; end')
  check([Graphics.poke_width, Graphics.poke_height] == [640, 480], 'aliases are not resolved per call')
end

# Measured behaviour kept for parity (DECISIONES.md, B-R6): the aliases are
# always installed, replacing the game's own definitions.
scenario('aliases_replace_game_definitions') do
  engine
  define(<<-'RUBY')
    module Graphics
      def self.poke_width; 111; end
      class << self
        def haveresizescreen; false; end
      end
    end
  RUBY
  load SCRIPT
  check(Graphics.poke_width == 512, 'game poke_width kept (parity says replace)')
  check(Graphics.haveresizescreen == true, 'haveresizescreen must answer true')
end

scenario('snapshot_follows_game') do
  engine
  marker = Object.new
  Graphics.snapshot = marker
  load SCRIPT
  check(Graphics.poke_snap_to_bitmap.equal?(marker), 'poke_snap_to_bitmap is not the same object')
  check(Graphics.mkxp_snap_to_bitmap.equal?(marker), 'mkxp_snap_to_bitmap is not the same object')
  game_snapshot_returns_nil
  check(Graphics.poke_snap_to_bitmap.nil? && Graphics.mkxp_snap_to_bitmap.nil?, 'aliases kept the old target')
end

# --- profile restorations (B-T3, B-T4, B-T5) -------------------------------------

['pokemon_titan', 'pokemon_uranium', 'pokemon_realidea'].each do |profile|
  scenario("native_snapshot_#{profile}") do
    engine
    write_profile(" #{profile}\n")
    game_snapshot_returns_nil
    native = Object.new
    native_snapshot(native)
    load SCRIPT
    check(Graphics.snap_to_bitmap.equal?(native), 'snap_to_bitmap not restored')
    check(Graphics.poke_snap_to_bitmap.equal?(native), 'poke_snap_to_bitmap not restored')
    check(Graphics.mkxp_snap_to_bitmap.equal?(native), 'mkxp_snap_to_bitmap not restored')
    $native_snapshot_args.clear
    Graphics.snap_to_bitmap(1, 2)
    Graphics.poke_snap_to_bitmap(3)
    check($native_snapshot_args == [[1, 2], [3]], "arguments not forwarded: #{$native_snapshot_args.inspect}")
  end
end

scenario('other_profiles_keep_game_snapshot') do
  engine
  game_snapshot_returns_nil
  native_snapshot(Object.new)
  cases = [
    ['pokemon_nova', lambda { write_profile('pokemon_nova') }],
    ['empty profile', lambda { write_profile('') }],
    ['no profile file', lambda { File.delete(work_path('.certified-profile')) }],
    ['unreadable profile', lambda { Dir.mkdir(work_path('.certified-profile')) }],
    ['no managed folder', lambda { MKXP.config_dir = nil }]
  ]
  cases.each do |label, prepare|
    prepare.call
    load SCRIPT
    check(Graphics.snap_to_bitmap.nil?, "#{label}: snap_to_bitmap was restored")
    check(Graphics.poke_snap_to_bitmap.nil?, "#{label}: poke_snap_to_bitmap was restored")
  end
end

scenario('profile_without_native_copy') do
  engine
  write_profile('pokemon_uranium')
  game_snapshot_returns_nil
  load SCRIPT
  check(Graphics.snap_to_bitmap.nil?, 'a snapshot was invented without the native copy')
end

['pokemon_realidea', 'pokemon_reminiscencia'].each do |profile|
  scenario("native_audio_#{profile}") do
    engine
    write_profile(profile)
    counting_audio
    load SCRIPT
    check(Audio.restored == 1, "restore ran #{Audio.restored} times")
    load SCRIPT
    check(Audio.restored == 1, 'a second load restored Audio again')
  end
end

scenario('native_audio_other_profile') do
  engine
  write_profile('pokemon_uranium')
  counting_audio
  load SCRIPT
  check(Audio.restored == 0, 'Audio restored for a profile that does not need it')
end

scenario('native_audio_absent') do
  engine
  write_profile('pokemon_realidea')
  load SCRIPT
  define('module Audio; end')
  load SCRIPT
  check(Graphics.poke_width == 512, 'load with an Audio lacking the restore method')
end

# --- graphics paths (B-T6, B-T7, B-R19, B-R20) ------------------------------------

scenario('graphics_path_strings') do
  engine
  load SCRIPT
  check('Graphics/test'.width == 512 && 'Graphics/test'.height == 384, 'path dimensions')
  check(Bitmap.made == 2 && Bitmap.disposed == 2, 'probe bitmaps were not released')
  ['ordinary', 'graphics/test', ' Graphics/test', 'Audio/BGM/x'].each do |text|
    [:width, :height].each do |dimension|
      error = nil
      begin
        text.send(dimension)
      rescue NoMethodError => caught
        error = caught
      end
      check(error, "#{text.inspect}.#{dimension} did not raise NoMethodError")
      check(error.message.include?("undefined method `#{dimension}'"), "message: #{error.message}")
    end
  end
  check('anything'.respond_to?(:width), 'String#width is expected to be public')
end

scenario('game_string_width_is_wrapped') do
  engine
  define("class String; def width(*args); [:game, args]; end; end")
  load SCRIPT
  check('Graphics/test'.width == 512, 'graphics path no longer measured')
  check('label'.width(3) == [:game, [3]], "the game's String#width was replaced")
  check(raises?(NoMethodError) { 'label'.height }, 'height for other strings must still raise')
end

def check_assignment(klass)
  sprite = klass.new
  made = Bitmap.made
  sprite.bitmap = 'Graphics/test'
  check(sprite.bitmap.is_a?(Bitmap) && sprite.bitmap.path == 'Graphics/test', "#{klass}: path not loaded")
  existing = Bitmap.new
  made = Bitmap.made
  sprite.bitmap = existing
  check(sprite.bitmap.equal?(existing), "#{klass}: bitmap replaced")
  sprite.bitmap = nil
  check(sprite.bitmap.nil?, "#{klass}: nil changed")
  sprite.bitmap = ''
  check(sprite.bitmap.nil? && sprite.assigned.nil?, "#{klass}: empty path not cleared")
  sprite.bitmap = 5
  check(sprite.assigned == 5, "#{klass}: non-string value transformed")
  check(Bitmap.made == made, "#{klass}: a Bitmap was created for a non-path value")
  check((sprite.bitmap = 'Graphics/x') == 'Graphics/x', "#{klass}: assignment value changed")
end

scenario('bitmap_assignment') do
  engine
  load SCRIPT
  check_assignment(Sprite)
  check_assignment(Plane)
  define('class LateSprite < Sprite; end; class LatePlane < Plane; end')
  check_assignment(LateSprite)
  check_assignment(LatePlane)
  check(Sprite.public_method_defined?(:bitmap=), 'Sprite#bitmap= is not public')
end

scenario('bitmap_assignment_plane_subclass') do
  engine
  define('Object.send(:remove_const, :Plane); class Plane < Sprite; end')
  load SCRIPT
  check_assignment(Sprite)
  check_assignment(Plane)
end

scenario('bitmap_path_errors_propagate') do
  engine
  define("class Bitmap; def initialize(path = nil); raise Errno::ENOENT, path.to_s; end; end")
  load SCRIPT
  check(raises?(Errno::ENOENT) { Sprite.new.bitmap = 'Graphics/missing' }, 'Bitmap.new error swallowed')
end

# --- ball animation guard (B-T8, B-R13, B-R14) --------------------------------------

BALL_MIXIN = <<'RUBY'
module PokeBattle_BallAnimationMixin
  def ballTracksHand(ball, traSprite, safariThrow = :mixin_default)
    $original_ball_calls << [ball, safariThrow]
    [:original, traSprite.bitmap.height]
  end
end
RUBY

def check_ball_guard(klass)
  animation = klass.new
  bare = Sprite.new
  $original_ball_calls = []
  check(animation.ballTracksHand(:ball, nil) == [-6, 202], 'nil trainer sprite')
  check(animation.ballTracksHand(:ball, bare) == [-6, 202], 'sprite without bitmap')
  check($original_ball_calls.empty?, 'original called for a guarded case')
  bare.bitmap = Bitmap.new
  check(animation.ballTracksHand(:ball, bare) == [:original, 384], 'valid sprite')
  check($original_ball_calls == [[:ball, :mixin_default]], "original calls: #{$original_ball_calls.inspect}")
  check(animation.ballTracksHand(:ball, bare, true) == [:original, 384], 'safari argument')
  check($original_ball_calls.last == [:ball, true], 'safari argument not passed')
  check($original_ball_calls.length == 2, 'original called more than once per call')
end

scenario('ball_guard') do
  engine
  define(BALL_MIXIN)
  define('class BallAnimation; include PokeBattle_BallAnimationMixin; end')
  load SCRIPT
  check_ball_guard(BallAnimation)
  define('class LateBallAnimation; include PokeBattle_BallAnimationMixin; end')
  check_ball_guard(LateBallAnimation)
end

scenario('ball_guard_for_mixin_defined_later') do
  engine
  load SCRIPT
  define(BALL_MIXIN)
  define('class BallAnimation; include PokeBattle_BallAnimationMixin; end')
  check_ball_guard(BallAnimation)
  define('class SecondBallAnimation; include PokeBattle_BallAnimationMixin; end')
  check_ball_guard(SecondBallAnimation)
end

scenario('include_unchanged') do
  engine
  load SCRIPT
  define('module FirstMixin; end; module SecondMixin; end; class Host; end')
  result = Host.send(:include, FirstMixin, SecondMixin)
  check(result.equal?(Host), 'include return value changed')
  check(Host.ancestors[0, 3] == [Host, FirstMixin, SecondMixin], "ancestors: #{Host.ancestors.inspect}")
  check(Module.private_method_defined?(:append_features), 'append_features visibility changed')
  check(Module.private_method_defined?(:include) == (RUBY_VERSION < '2.1'), 'include visibility changed')
end

scenario('battle_mixin_v20_untouched') do
  engine
  define(<<-'RUBY')
    module Battle; module Scene; module Animation
      module BallAnimationMixin
        def ballTracksHand(ball, traSprite, safariThrow = false); :v20; end
      end
    end; end; end
    class V20Animation; include Battle::Scene::Animation::BallAnimationMixin; end
  RUBY
  load SCRIPT
  check(V20Animation.new.ballTracksHand(:ball, nil) == :v20, 'the v20/21 mixin was patched')
end

# --- trainer sprites in any letter case (B-T9, B-R15) --------------------------------

TRAINER_TYPE = <<'RUBY'
module GameData
  class TrainerType
    Data = Struct.new(:id, :id_number)
    class << self
      attr_accessor :original_result, :data
      def check_file(tr_type, path, optional_suffix = '', suffix = '')
        $exact_calls << [tr_type, path, optional_suffix, suffix]
        original_result
      end
      def try_get(tr_type); data; end
    end
  end
end
class << Dir
  alias_method :counted_entries, :entries
  def entries(*args); $dir_listings += 1; counted_entries(*args); end
end
RUBY

def trainer_folder(name, files)
  folder = work_path(name)
  Dir.mkdir(folder)
  files.each { |file| write_file(File.join(folder, file), 'image') }
  folder + '/'
end

scenario('trainer_any_case') do
  engine
  define(TRAINER_TYPE)
  $exact_calls = []
  $dir_listings = 0
  load SCRIPT
  trainers = GameData::TrainerType
  trainers.data = GameData::TrainerType::Data.new(:ACE, 7)

  folder = trainer_folder('upper', ['ACE.PNG'])
  check(trainers.check_file(:ACE, folder) == folder + 'ACE', 'ACE.PNG')
  check($exact_calls.last == [:ACE, folder, '', ''], 'original not called first with the same arguments')
  folder = trainer_folder('lower', ['ace.png'])
  check(trainers.check_file(:ACE, folder) == folder + 'ace', 'ace.png')
  folder = trainer_folder('number', ['007.gif'])
  check(trainers.check_file(:ACE, folder) == folder + '007', '007.gif')
  folder = trainer_folder('suffix', ['ACE_0.png'])
  check(trainers.check_file(:ACE, folder, '_0') == folder + 'ACE_0', 'optional suffix')
  folder = trainer_folder('suffix_missing', ['ace.png'])
  check(trainers.check_file(:ACE, folder, '_0') == folder + 'ace', 'fallback without the optional suffix')
  folder = trainer_folder('order', ['007.png', 'Ace.png'])
  check(trainers.check_file(:ACE, folder) == folder + 'Ace', 'name must be tried before number')
  folder = trainer_folder('other_types', ['ACE.jpg', 'ACE.txt'])
  check(trainers.check_file(:ACE, folder).nil?, 'only .png and .gif count')
  folder = trainer_folder('prefixed', ['TRAINER_ace.png'])
  check(trainers.check_file(:ACE, folder + 'trainer_') == folder + 'TRAINER_ace', 'file-name prefix in path')
  check(trainers.check_file(:ACE, work_path('missing') + '/').nil?, 'missing folder')

  trainers.data = Struct.new(:id).new(:ACE)
  folder = trainer_folder('no_number', ['007.gif'])
  check(trainers.check_file(:ACE, folder).nil?, 'three-digit name tried without id_number')
  trainers.data = nil
  check(trainers.check_file(:ACE, trainer_folder('no_data', ['ACE.png'])).nil?, 'try_get nil')

  trainers.data = GameData::TrainerType::Data.new(:ACE, 7)
  trainers.original_result = 'Graphics/Trainers/ACE'
  listings = $dir_listings
  check(trainers.check_file(:ACE, 'Graphics/Trainers/') == 'Graphics/Trainers/ACE', 'original hit changed')
  check($dir_listings == listings, 'a folder was listed although the original found the file')
end

scenario('trainer_lookup_needs_gamedata') do
  engine
  load SCRIPT
  $exact_calls = []
  $dir_listings = 0
  define(TRAINER_TYPE)
  GameData::TrainerType.data = GameData::TrainerType::Data.new(:ACE, 7)
  folder = trainer_folder('late', ['ace.png'])
  check(GameData::TrainerType.check_file(:ACE, folder).nil?,
        'check_file was patched although GameData appeared after the postload')
end

# --- loading (B-T10, B-T11, B-T12, B-R16, B-R17) -------------------------------------

scenario('reload_without_stacking') do
  engine
  write_profile('pokemon_realidea')
  game_snapshot_returns_nil
  native = Object.new
  native_snapshot(native)
  counting_audio
  define(BALL_MIXIN)
  define('class BallAnimation; include PokeBattle_BallAnimationMixin; end')
  define(TRAINER_TYPE)
  $exact_calls = []
  $dir_listings = 0
  layers = String.ancestors.length
  warnings = with_warnings_captured do
    load SCRIPT
    load SCRIPT
  end
  check(warnings.empty?, "warnings on reload: #{warnings}")
  check(String.ancestors.length == layers, 'String gained ancestors')
  check(Graphics.snap_to_bitmap.equal?(native) && Graphics.mkxp_snap_to_bitmap.equal?(native), 'snapshot')
  check(Audio.restored == 1, 'Audio restored twice')
  check_ball_guard(BallAnimation)
  check_assignment(Sprite)
  check(['Graphics/a'.width, 'Graphics/a'.height] == [512, 384], 'path dimensions')
  GameData::TrainerType.data = GameData::TrainerType::Data.new(:ACE, 7)
  $exact_calls = []
  GameData::TrainerType.check_file(:ACE, trainer_folder('reload', ['ace.png']))
  check($exact_calls.length == 1, 'check_file wrapped twice')
end

# --- PokemonSystem#screensize --------------------------------------------------

PRELOAD = File.join(ENGINE_ROOT, 'scripts', 'preload', 'pokemon_compat.rb')

# The engine loads PRELOAD before the game's scripts and SCRIPT after them.
def run_game_scripts(source)
  engine
  define('class RGSSError < StandardError; end; class Window; end; class Viewport; end; class Tilemap; end')
  load PRELOAD
  define(source)
  load SCRIPT
end

scenario('options_class_may_have_its_own_superclass') do
  run_game_scripts('class OptionsBase; end; class PokemonSystem < OptionsBase; end')
  check(PokemonSystem.superclass == OptionsBase, 'the superclass is the one the game chose')
  options = PokemonSystem.new
  check(options.screensize == 1.0, 'a fork without screensize reads the normal size')
  options.screensize = 2
  check(options.screensize == 2, 'and can change it')
end

scenario('options_class_keeps_its_own_screensize') do
  run_game_scripts('class PokemonSystem; attr_writer :screensize; def screensize; @screensize || 3; end; end')
  check(PokemonSystem.new.screensize == 3, "the game's own screensize wins")
end

scenario('no_options_class_is_invented') do
  run_game_scripts('')
  check(!Object.const_defined?(:PokemonSystem), 'a game without PokemonSystem got one')
end

scenario('loads_with_nothing') do
  [:Graphics, :Sprite, :Plane, :Bitmap, :Audio, :GameData, :MKXP].each do |name|
    check(!Object.const_defined?(name), "#{name} unexpectedly defined")
  end
  load SCRIPT
  check(raises?(NameError) { 'Graphics/x'.width }, 'no Bitmap: path measuring must fail loudly')
end

scenario('loads_with_only_graphics') do
  define('module Graphics; def self.width; 320; end; def self.height; 240; end; end')
  load SCRIPT
  check([Graphics.poke_width, Graphics.poke_height, Graphics.haveresizescreen] == [320, 240, true],
        'aliases without the rest of the engine')
end

scenario('legacy_include_private') do
  define(LEGACY)
  check(Module.private_method_defined?(:include), 'legacy mode did not apply')
  engine
  define(BALL_MIXIN)
  load SCRIPT
  define('class BallAnimation; include PokeBattle_BallAnimationMixin; end')
  check_ball_guard(BallAnimation)
  check_assignment(Sprite)
  check_assignment(Plane)
  check(['Graphics/a'.width, 'Graphics/a'.height] == [512, 384], 'path dimensions')
end

scenario('failing_section_is_isolated') do
  engine
  Graphics.freeze
  load SCRIPT
  check(!Graphics.respond_to?(:poke_width), 'frozen Graphics was modified')
  check(MKXP.log.any? { |line| line.include?('Graphics aliases') }, "failure not logged: #{MKXP.log.inspect}")
  check('Graphics/a'.width == 512, 'String section skipped after an unrelated failure')
  check_assignment(Sprite)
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
