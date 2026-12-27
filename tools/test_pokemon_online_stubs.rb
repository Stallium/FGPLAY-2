# Behaviour tests for scripts/postload/pokemon_online_stubs.rb
# Ruby 1.8.7 syntax on purpose: the same file runs on 1.8.7, 1.9.3 and 3.1.
#
# No game in the test suite uses these modules, so the scenarios stand in
# for the game definitions. Each scenario runs in its own interpreter:
#   ruby test_pokemon_online_stubs.rb --list
#   ruby test_pokemon_online_stubs.rb SCENARIO [WORK_DIR]
# Scripts/ios-engine/test-compat-stubs.py runs every scenario on every Ruby.

ENGINE_ROOT = File.expand_path('..', File.dirname(__FILE__))
SCRIPT = File.join(ENGINE_ROOT, 'scripts', 'postload', 'pokemon_online_stubs.rb')

$scenarios = []
def scenario(name, &body)
  $scenarios << [name, body]
end

def check(condition, message)
  raise "FAIL: #{message}" unless condition
end

class WarningSink
  attr_reader :text
  def initialize; @text = ''; end
  def write(*parts); parts.each { |part| @text << part.to_s }; 0; end
  def flush; self; end
end

def define(source)
  eval(source, TOPLEVEL_BINDING)
end

# What the engine's preloads leave behind for an Essentials profile.
ENGINE = <<'RUBY'
module MKXP
  @log = []
  def self.puts(text); @log << text.to_s; end
  def self.log; @log; end
end
class PokemonSystem; end
RUBY

BERKA_NAMES = ['ConFtp', 'ConHttp', 'ConIn', 'DownFtp', 'Mkdir', 'NoFFtpEx',
               'NoFFtpIn', 'NoFile', 'TranHttp', 'UpFtp']

def stubbed_names
  [:Downloader, :Berka, :GameJolt, :ADIK, :FontInstaller]
end

# --- gate (D-T1, D-R1) -------------------------------------------------------------

def check_nothing_installed
  stubbed_names.each do |name|
    check(!Object.const_defined?(name), "#{name} defined without a PokemonSystem class")
  end
  check(!respond_to?(:autosave, true), 'autosave defined without a PokemonSystem class')
  check(!respond_to?(:pbGetTextFromInternet, true), 'pbGetTextFromInternet defined without the gate')
end

scenario('gate_without_pokemon_system') do
  load SCRIPT
  check_nothing_installed
end

scenario('gate_with_pokemon_system_module') do
  define('module PokemonSystem; end')
  load SCRIPT
  check_nothing_installed
end

# Folder-based script loaders define PokemonSystem after this postload.
scenario('gate_with_the_essentials_preload') do
  define('module MKXP; def self.puts(text); end; end')
  [:Sprite, :Window, :Viewport, :Plane, :Tilemap].each { |name| define("class #{name}; end") }
  load File.join(ENGINE_ROOT, 'scripts', 'preload', 'pokemon_compat.rb')
  load SCRIPT
  check(Object.const_defined?(:GameJolt), 'an Essentials profile must get the offline answers')
end

# --- the stubs (D-T2 ... D-T10) -------------------------------------------------------

scenario('downloader') do
  define(ENGINE)
  load SCRIPT
  check(Downloader.instance_of?(Module), 'Downloader must be a module')
  values = [Downloader.downloading?, Downloader.update, Downloader.progress?,
            Downloader.download('u', 'f'), Downloader.createIfNecessary('f'),
            Downloader.finishUp, Downloader.startNext]
  check(values == [false, nil, 100, nil, nil, nil, nil], "Downloader answers #{values.inspect}")
end

scenario('berka') do
  define(ENGINE)
  load SCRIPT
  names = Berka::NetErrorErr.constants.map { |name| name.to_s }.sort
  check(names == BERKA_NAMES.sort, "constants: #{names.inspect}")
  texts = BERKA_NAMES.map { |name| Berka::NetErrorErr.const_get(name) }
  check(texts.all? { |text| text.is_a?(String) && text.frozen? && !text.empty? }, 'texts')
  check(texts.uniq.length == 10, 'texts must differ')
  check(Berka.instance_of?(Module) && Berka::NetErrorErr.instance_of?(Module), 'Berka modules')
end

scenario('text_from_internet') do
  define(ENGINE)
  load SCRIPT
  check(pbGetTextFromInternet('http://x') == '', 'pbGetTextFromInternet')
  check(Object.private_method_defined?(:pbGetTextFromInternet), 'must be a top-level function')
end

scenario('font_installer_from_game') do
  define(ENGINE)
  define(<<-'RUBY')
    module FontInstaller
      Notify = 'notify'
      Names = ['Power Green']
      def self.getFontFolder; 'C:/Windows/Fonts'; end
      def self.install; raise 'registry'; end
    end
  RUBY
  load SCRIPT
  check(FontInstaller.install.nil?, 'install')
  check(FontInstaller::Notify == 'notify' && FontInstaller::Names == ['Power Green'], 'game constants lost')
  check(FontInstaller.getFontFolder == 'C:/Windows/Fonts', 'game method lost')
end

scenario('font_installer_missing') do
  define(ENGINE)
  load SCRIPT
  check(FontInstaller.install.nil? && FontInstaller.instance_of?(Module), 'FontInstaller created')
end

scenario('autosave_missing') do
  define(ENGINE)
  load SCRIPT
  check(autosave.nil? && autosave(1, 'slot').nil? && autosave(1).nil?, 'autosave')
  check(Kernel.autosave.nil?, 'Kernel.autosave')
  check(Kernel.private_method_defined?(:autosave), 'autosave must be private in Kernel')
end

scenario('autosave_from_game') do
  define(ENGINE)
  define('def autosave(*args); :game; end')
  load SCRIPT
  check(autosave == :game, "the game's autosave lost")
end

scenario('autosave_already_in_kernel') do
  define(ENGINE)
  define('module Kernel; def autosave(*args); :kernel; end; private :autosave; end')
  load SCRIPT
  check(autosave == :kernel, "Kernel's existing autosave replaced")
end

scenario('gamejolt_values') do
  define(ENGINE)
  load SCRIPT
  g = GameJolt
  check(g.instance_of?(Module), 'GameJolt must be a module')
  check(g.login == true && g.login_status == -1 && g.is_logged_in == false, 'login state')
  check(g.call == true && g.authenticate('a', 'b') == true, 'call/authenticate')
  check(g.has_already_got_trophy?(1) == false && g.award_trophy(1).nil?, 'trophies')
  check(g.submit_score(5, 1, 2) == false && g.submit_score(5) == false, 'submit_score')
  check(g.show_highscores(1).nil? && g.sync_trophies.nil? && g.get_userdata_string.nil?, 'nil answers')
  check(g.get_error == '' && g.get_highscores_formatted(1, 2) == '' && g.get_highscores(1).nil?, 'scores')
  check(g.has_login_data.is_a?(String) && !g.has_login_data.empty?, 'has_login_data')
  first = g.do_request('http://x')
  check(first == { 'success' => 'false' } && !first.equal?(g.do_request('http://x')), 'do_request')
  check(g.make_bool('true') == true, "make_bool('true')")
  ['false', nil, true, 'True', :true].each do |value|
    check(g.make_bool(value) == false, "make_bool(#{value.inspect})")
  end
end

scenario('gamejolt_state') do
  define(ENGINE)
  load SCRIPT
  GameJolt.instance_variable_set(:@login_status, 5)
  check(GameJolt.login_status == 5, 'forced state')
  check(GameJolt.reset_status == -1 && GameJolt.login_status == -1, 'reset_status')
  GameJolt.instance_variable_set(:@login_status, 5)
  $user = 'u'
  $password = 'p'
  check(GameJolt.logoff.nil?, 'logoff value')
  check($user.nil? && $password.nil? && GameJolt.login_status == -1, 'logoff state')
end

scenario('gamejolt_enter_text') do
  define(ENGINE)
  load SCRIPT
  $inputText = :old
  check(GameJolt.enter_text.nil? && $inputText == :old, 'without pbEnterText')
  $entered = []
  define('def pbEnterText(*args); $entered << args; "zed"; end')
  check(GameJolt.enter_text('Hi', nil, 12) == 'zed' && $inputText == 'zed', 'with pbEnterText')
  check($entered.last == ['Hi', 0, 12, '', 3, nil], "arguments: #{$entered.last.inspect}")
  GameJolt.enter_text
  check($entered.last == ['', 0, 30, '', 3, nil], "default arguments: #{$entered.last.inspect}")
end

scenario('adik') do
  define(ENGINE)
  load SCRIPT
  data = ADIK::DATA
  check(data::AUTOSAVE == false && data::DATA_PATH == 'CURRENT' && data::FILENAME == 'gjdata.data', 'values')
  check(data::DATA_PATH.frozen? && data::FILENAME.frozen?, 'texts frozen')
  check(data::FOLDER == [] && data::FOLDER.frozen?, 'FOLDER')
end

# --- coexistence (D-T11, D-T12, D-R2, D-R11) ------------------------------------------

scenario('game_methods_kept') do
  define(ENGINE)
  define(<<-'RUBY')
    module GameJolt
      def self.custom; :kept; end
      def self.login; :game; end
    end
    module Downloader
      def self.mine; :kept; end
      def self.download(url, filename); :game; end
    end
    module Berka
      module NetErrorErr
        ConFtp = 'game text'
        Extra = 'kept'
      end
    end
  RUBY
  load SCRIPT
  check(GameJolt.custom == :kept && Downloader.mine == :kept, 'unlisted game methods lost')
  check(GameJolt.login == true && Downloader.download('u', 'f').nil?, 'listed methods not replaced')
  check(Berka::NetErrorErr::Extra == 'kept', 'unlisted constant lost')
  check(Berka::NetErrorErr::ConFtp != 'game text' && Berka::NetErrorErr::ConFtp.frozen?, 'ConFtp not replaced')
end

scenario('type_conflict_is_isolated') do
  define(ENGINE)
  define('class GameJolt; def self.login; :game_class; end; end; class Downloader; end')
  load SCRIPT
  check(GameJolt.instance_of?(Class) && GameJolt.login == :game_class, 'the game class was changed')
  check(Downloader.instance_of?(Class), 'Downloader class changed')
  check(ADIK::DATA::AUTOSAVE == false, 'ADIK skipped after the conflict')
  check(Berka::NetErrorErr.constants.length == 10, 'Berka skipped after the conflict')
  check(FontInstaller.install.nil? && autosave.nil? && pbGetTextFromInternet('x') == '', 'later blocks skipped')
  logged = MKXP.log.select { |line| line.include?('GameJolt') || line.include?('Downloader') }
  check(logged.length >= 2, "conflicts not logged: #{MKXP.log.inspect}")
end

scenario('without_mkxp') do
  define('class PokemonSystem; end; class GameJolt; end')
  load SCRIPT
  check(Downloader.progress? == 100 && GameJolt.instance_of?(Class), 'load without MKXP')
end

# --- loading (D-T13, D-R12, D-R13) -------------------------------------------------------

scenario('reload_quietly') do
  define(ENGINE)
  globals = global_variables.map { |name| name.to_s }.sort
  sink = WarningSink.new
  $VERBOSE = true
  $stderr = sink
  load SCRIPT
  load SCRIPT
  $stderr = STDERR
  $VERBOSE = false
  check(sink.text.empty?, "warnings on reload: #{sink.text}")
  # The parser registers the globals the stubs mention ($inputText, $user,
  # $password); none of them may hold a value until enter_text/logoff run.
  allowed = ['$VERBOSE', '$inputText', '$user', '$password']
  added = global_variables.map { |name| name.to_s }.sort - globals - allowed
  check(added.empty?, "globals created: #{added.inspect}")
  check($inputText.nil? && $user.nil? && $password.nil?, 'globals assigned while loading')
  check(Downloader.progress? == 100 && GameJolt.login_status == -1, 'values after reload')
  check(Berka::NetErrorErr.constants.length == 10 && ADIK::DATA::FOLDER.frozen?, 'constants after reload')
end

scenario('constants_set_quietly_over_game_values') do
  define(ENGINE)
  define("module ADIK; module DATA; AUTOSAVE = true; FOLDER = ['x']; end; end")
  sink = WarningSink.new
  $VERBOSE = true
  $stderr = sink
  load SCRIPT
  $stderr = STDERR
  $VERBOSE = false
  check(sink.text.empty?, "constant warnings: #{sink.text}")
  check(ADIK::DATA::AUTOSAVE == false && ADIK::DATA::FOLDER == [], 'game values not replaced')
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
