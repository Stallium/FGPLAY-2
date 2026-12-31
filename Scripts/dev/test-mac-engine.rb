#!/usr/bin/env ruby
# Behaviour tests for the built Mac helpers (BuildArtifacts/MKXP). Every case
# writes a tiny synthetic game, starts the real engine on it in an isolated
# home and save folder, and compares what the game's own scripts observed.
# A small window opens and closes for each case.
#
# Run:  ruby Scripts/dev/test-mac-engine.rb [--helpers DIR] [--only TEXT] [ruby18 ruby19 ruby30]
# Exit status: 0 when every case passes, 1 otherwise, 2 without helpers.
require 'fileutils'
require 'json'
require 'timeout'
require 'tmpdir'
require 'zlib'

REPO = File.expand_path('../..', File.dirname(__FILE__))
helpers = File.join(REPO, 'BuildArtifacts', 'MKXP')
variants = []
only = ''
arguments = ARGV.dup
until arguments.empty?
  argument = arguments.shift
  case argument
  when '--helpers' then helpers = File.expand_path(arguments.shift)
  when '--only' then only = arguments.shift
  else variants << argument
  end
end
variants = %w[ruby18 ruby19 ruby30] if variants.empty?

SYSTEMS = {
  1 => ['RGSS104E.dll', 'Scripts.rxdata'],
  2 => ['RGSS202E.dll', 'Scripts.rvdata'],
  3 => ['System\\RGSS301.dll', 'Scripts.rvdata2']
}
LIMIT = 20 # seconds; every case ends by itself in about one, the stuck game in ten
NOTE = "def note(text) File.open(ENV['FGPLAY_TEST_OUT'], 'a') { |f| f.puts(text) } end\n"

# Runs one game and returns [lines it noted, how the engine ended, its log]. An
# abandoned game loses the app that opened it once it is running. With windows,
# the game gets the Win32API of the helper, as every game does from the app.
def play(helper, rgss, sections, postload = nil, files = {}, abandoned = false, windows = false)
  library, archive = SYSTEMS[rgss]
  Dir.mktmpdir('fgplay-mac-engine') do |root|
    root = File.realpath(root)
    game = File.join(root, 'game')
    %w[game/Data game/Movies save home].each { |name| FileUtils.mkdir_p(File.join(root, name)) }
    File.binwrite(File.join(game, 'Game.ini'),
                  "[Game]\r\nLibrary=#{library}\r\nScripts=Data\\#{archive}\r\nTitle=Engine test\r\n")
    scripts = [['Notes', NOTE]] + sections
    File.binwrite(File.join(game, 'Data', archive),
                  Marshal.dump(scripts.map { |name, code| [1, name, Zlib::Deflate.deflate(code)] }))
    files.each { |name, bytes| File.binwrite(File.join(game, name), bytes) }
    config = { 'rgssVersion' => rgss, 'gameFolder' => game, 'execName' => 'Game' }
    if windows
      config['preloadScript'] = [File.expand_path('../../Resources/preload/win32_wrap.rb', helper)]
    end
    if postload
      config['postloadScript'] = [File.join(root, 'postload.rb')]
      File.binwrite(config['postloadScript'][0], postload)
    end
    File.write(File.join(root, 'mkxp.json'), JSON.generate(config))
    out = File.join(root, 'out.txt')
    environment = {
      'HOME' => File.join(root, 'home'), 'CFFIXED_USER_HOME' => File.join(root, 'home'),
      'TMPDIR' => root, 'PATH' => '/usr/bin:/bin', 'USER' => ENV['USER'],
      'MKXPZ_CONFIG_PATH' => File.join(root, 'mkxp.json'), 'MKXPZ_SAVE_ROOT' => File.join(root, 'save'),
      'RPGMR_NETWORK_POLICY' => 'certified_offline', 'FGPLAY_TEST_OUT' => out
    }
    environment.update('RPGMR_CONTROL_PROTOCOL' => '1', 'MKXPZ_HOST_EXPLAINS_ERRORS' => '1') if abandoned
    app_end, app = IO.pipe
    pid = Process.spawn(environment, helper, :unsetenv_others => true, :in => app_end,
                        [:out, :err] => File.join(root, 'log.txt'))
    app_end.close
    ending = begin
      Timeout.timeout(LIMIT) do
        sleep 0.05 until !abandoned || File.exist?(out)
        app.close if abandoned
        Process.wait(pid)
      end
      $?.success? ? 'closed' : "crashed (#{$?.to_s.sub(/\Apid \d+ /, '')})"
    rescue Timeout::Error
      Process.kill('KILL', pid)
      Process.wait(pid)
      'still running'
    end
    app.close unless app.closed?
    [File.exist?(out) ? File.read(out).split("\n") : [], ending, File.read(File.join(root, 'log.txt'))]
  end
end

MSGBOX = <<-'RUBY'
[:msgbox, :msgbox_p].each do |name|
  note("#{name} #{Kernel.respond_to?(name)} #{Object.new.respond_to?(name, true)}")
end
exit
RUBY
# Leaving: the game keeps placing its window, or never gives way at all.
CENTER = "note('playing')\nloop { Graphics.center; Graphics.center; Graphics.update }\n"
STUCK = "note('playing')\nloop { }\n"
POSTLOAD = "note('postload sees ' + (defined?(Patched) ? 'the game' : 'nothing'))\n"
FIRST = ['Patched', "class Patched; end\nnote('scripts')\n"]
MOVIE = <<-'RUBY'
Dir.entries('Movies').sort.each do |name|
  next if name =~ /\A\./
  begin
    started = Time.now
    Graphics.play_movie('Movies/' + name)
    note("#{name} skipped #{Time.now - started < 2 ? 'at once' : 'late'}")
  rescue StandardError => error
    note("#{name} #{error.class}")
  end
end
note('game goes on')
exit
RUBY
MOVIES = {
  'Movies/damaged.ogv' => "OggS\0\2".b + "\0".b * 5000,
  'Movies/empty.ogv' => '',
  'Movies/intro.mp4' => "\0\0\0\x20ftypisom".b + "\0".b * 5000,
  'Movies/renamed.ogv' => 'RIFF....AVI LIST'.b + "\0".b * 5000
}

# Many games carry WebP pictures under a ".png" name (3 x 2, see
# Scripts/ios-engine/test-webp-picture.py).
WEBP = <<'RUBY'
begin
  picture = Bitmap.new('Movies/picture')
  colors = [[0, 0], [1, 0], [2, 0]].map do |x, y|
    color = picture.get_pixel(x, y)
    [color.red, color.green, color.blue, color.alpha].map { |value| value.round }.join(',')
  end
  note("#{picture.width}x#{picture.height} #{colors.join(' ')}")
rescue Exception => error
  note("#{error.class} #{error.message}")
end
begin
  Bitmap.new('Movies/damaged')
  note('a damaged picture was accepted')
rescue Exception
  note('a damaged picture is an error the game can handle')
end
exit
RUBY
PICTURE = 'UklGRlAAAABXRUJQVlA4TEMAAAAvAkAAEC+gkG0E6CDOn+IFOigibZvx+fd0R4dTyDYCNJJT+NRPUGHbNkjp8f49' \
          'CAAQTwXl7J9vhYCETMknA0T0PzYAAA=='.unpack('m')[0]
PICTURES = { 'Movies/picture.png' => PICTURE, 'Movies/damaged.png' => PICTURE[0, 30] }

# Many Pokemon games read the keyboard by themselves, and answer press? from
# their own list. The first reading asks about the mouse (1, 2 and 4) while
# that list is still being made; 38 to 40 are its buttons in the engine.
OWN_KEYS = <<'RUBY'
module Input
  STATE = Win32API.new('user32', 'GetAsyncKeyState', 'i', 'i')
  def self.keys_of(button)
    (38..40).include?(button) ? [0x57] : []
  end
  def self.press?(button)
    keys_of(button).any? { |key| @held[key] > 0 }
  end
  def self.update
    @held = []
    256.times { |key| @held[key] = STATE.call(key) & 0x8000 }
  end
end
begin
  Input.update
  note("#{Input.press?(38)} and the game goes on")
rescue Exception => error
  note("#{error.class} #{error.message}")
end
exit
RUBY

CASES = [
  ['msgbox exists in XP games', 1, [['Main', MSGBOX]], nil, {},
   ['msgbox true true', 'msgbox_p true true']],
  ['msgbox exists in VX games', 2, [['Main', MSGBOX]], nil, {},
   ['msgbox true true', 'msgbox_p true true']],
  ['msgbox exists in VX Ace games', 3, [['Main', MSGBOX]], nil, {},
   ['msgbox true true', 'msgbox_p true true']]
] + [1, 2].flat_map do |rgss|
  maker = rgss == 1 ? 'XP' : 'VX'
  [["#{maker} postload runs once, before Main", rgss,
    [FIRST, ['Main', "note('Main')\n"], ['After', "note('After')\nexit\n"]], POSTLOAD, {},
    ['scripts', 'postload sees the game', 'Main', 'After']],
   ["#{maker} postload runs before the last script without a Main", rgss,
    [FIRST, ['Start', "note('Start')\nexit\n"]], POSTLOAD, {},
    ['scripts', 'postload sees the game', 'Start']]]
end + [
  ['VX Ace postload runs once, from rgss_main', 3,
   [FIRST, ['Main', "note('Main')\nrgss_main { note('inside'); exit }\n"]], POSTLOAD, {},
   ['scripts', 'Main', 'postload sees the game', 'inside']],
  ['movies that cannot be decoded are skipped', 1, [['Main', MOVIE]], nil, MOVIES,
   MOVIES.keys.sort.map { |name| File.basename(name) + ' skipped at once' } + ['game goes on']],
  ['WebP pictures are read whatever their name says', 1, [['Main', WEBP]], nil, PICTURES,
   ['3x2 255,0,0,255 0,128,0,255 10,20,30,255', 'a damaged picture is an error the game can handle']],
  ['games with their own keyboard can ask about the mouse', 1, [['Main', OWN_KEYS]], nil, {},
   ['false and the game goes on'], nil, true],
  ['a game that is placing its window can be left', 1, [['Main', CENTER]], nil, {}, ['playing'], 'closed'],
  ['a game that never answers is left without a crash', 1, [['Main', STUCK]], nil, {}, ['playing'], 'crashed (exit 1)']
]

cases = CASES.select { |title, *| title.include?(only) }
failures = 0
variants.each do |variant|
  helper = File.join(helpers, variant, 'mkxp-z.app', 'Contents', 'MacOS', 'mkxp-z-arm64')
  unless File.executable?(helper)
    $stderr.puts "no helper at #{helper}; build it with Scripts/build_mkxp_helpers.sh"
    exit 2
  end
  cases.each do |title, rgss, sections, postload, files, expected, left, windows|
    noted, ending, log = play(helper, rgss, sections, postload, files, !left.nil?, windows)
    passed = noted == expected && ending == (left || 'closed')
    failures += 1 unless passed
    puts "#{passed ? 'PASS' : 'FAIL'} #{variant} #{title}"
    puts "     noted #{noted.inspect}, engine #{ending}", log.lines.last(8).map { |line| "     | #{line}" } unless passed
    $stdout.flush
  end
end
puts "#{variants.size * cases.size - failures}/#{variants.size * cases.size} passed"
exit(failures.zero? ? 0 : 1)
