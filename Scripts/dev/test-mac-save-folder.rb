#!/usr/bin/env ruby
# encoding: utf-8
# Behaviour tests for ThirdParty/mkxp-z/scripts/preload/save_folder.rb: where
# the saves of an RPG Maker game go on the Mac when the game names them in its
# own folder. Uses only what Ruby 1.8 has, so it runs on 1.8.7, 1.9.3, 2.6
# and 3.x.
#
# Run: ruby Scripts/dev/test-mac-save-folder.rb [--without]
# --without: does not load the script, to see which checks depend on it.

SCRIPT = File.expand_path('../../ThirdParty/mkxp-z/scripts/preload/save_folder.rb', File.dirname(__FILE__))
WORK = File.join(ENV['TMPDIR'] || '/tmp', "fgplay-save-folder-#{Process.pid}")
$stdout.sync = true
# As the engine does.
Encoding.default_external = 'UTF-8' if defined?(Encoding)
$failures = 0
$checks = 0

def check(name, value, expected = true)
  $checks += 1
  return if value == expected || (value.is_a?(String) && expected.is_a?(String) && value.unpack('C*') == expected.unpack('C*'))
  $failures += 1
  puts "FAIL #{name}: #{value.inspect} instead of #{expected.inspect}"
end

def clean(path)
  system('/bin/rm', '-rf', path)
end

module Kernel
  # The engine's own functions, over plain files.
  def load_data(path, raw = false)
    File.open(path, 'rb') { |file| raw ? file.read : Marshal.load(file.read) }
  end

  def save_data(object, path)
    File.open(path, 'wb') { |file| file.write(Marshal.dump(object)) }
    nil
  end
  module_function :load_data, :save_data
end

# The engine's own: it only remembers which file it was asked for.
class Bitmap
  attr_reader :file

  def initialize(*args)
    @file = args[0]
  end
end

clean(WORK)
Dir.mkdir(WORK)
WORK_REAL = Dir.chdir(WORK) { Dir.pwd }
SAVES = File.join(WORK_REAL, 'Partidas')
GAME = File.join(WORK_REAL, 'Juego')
Dir.mkdir(SAVES)
Dir.mkdir(GAME)
Dir.mkdir(File.join(GAME, 'Data'))
at_exit do
  # Cut short by an error, the checks that did run prove nothing.
  if $! && !$!.is_a?(SystemExit)
    $failures += 1
    $checks += 1
    puts "FAIL stopped by #{$!.class}: #{$!.message} (#{$!.backtrace.first})"
  end
  Dir.chdir('/')
  clean(WORK)
  puts "MAC-SAVE-FOLDER #{$failures == 0 ? 'PASS' : 'FAIL'} #{$checks - $failures}/#{$checks} on Ruby #{RUBY_VERSION}"
  exit!($failures == 0 ? 0 : 1)
end

# Straight to the disk, whatever Ruby's methods have become.
def disk(path)
  text = `/bin/cat "#{path}" 2>/dev/null`
  $?.exitstatus == 0 ? text : nil
end

def put(path, text)
  IO.popen("/bin/cat > \"#{path}\"", 'w') { |pipe| pipe.write(text) }
end

def write(path, text, mode = 'wb')
  File.open(path, mode) { |file| file.write(text) }
end

def error
  yield
  nil
rescue SystemCallError => e
  e.class
end

# What comes with the game, and a save up to build 37 left behind.
put(File.join(GAME, 'Data/Map001.rxdata'), 'mapa')
put(File.join(GAME, 'Demo.rxdata'), 'de fabrica')
put(File.join(GAME, 'Extra.rxdata'), 'uno')
put(File.join(SAVES, 'Partida 1.rxdata'), 'cuarenta horas')
File.symlink(File.join(SAVES, 'Partida 1.rxdata'), File.join(GAME, 'Game.rxdata'))
put(File.join(SAVES, 'keybindings.mkxp1'), 'teclas')

Dir.chdir(GAME)
ENV['MKXPZ_SAVE_ROOT'] = SAVES + '/'
unless ARGV.include?('--without')
  load SCRIPT
# On Ruby 1.8 the app adds these after the script, and no `ascii_only?`.
unless ''.respond_to?(:force_encoding)
  class String
    def force_encoding(*names)
      self
    end

    def encode(*names)
      dup
    end
  end
end
  load SCRIPT # twice, as the engine may do
end

# VX Ace and VX: File.open, exist?, glob, mtime, delete.
write('Save01.rvdata2', 'a')
check 'a bare name goes to the save folder', disk("#{SAVES}/Save01.rvdata2"), 'a'
check 'and not to the game', disk("#{GAME}/Save01.rvdata2"), nil
check 'exist?', File.exist?('Save01.rvdata2')
check 'FileTest.exist?', FileTest.exist?('Save01.rvdata2')
check 'read back', File.open('Save01.rvdata2', 'rb') { |f| f.read }, 'a'
check 'IO.read', IO.read('Save01.rvdata2'), 'a'
check 'File.read', File.read('Save01.rvdata2'), 'a'
check 'File.size', File.size('Save01.rvdata2'), 1
check 'File.stat', File.stat('Save01.rvdata2').size, 1
check 'File.mtime', (Time.now - File.mtime('Save01.rvdata2')).abs < 60
check 'open', open('Save01.rvdata2', 'rb') { |f| f.read }, 'a'
check 'glob with the pattern of VX Ace', Dir.glob('Save*.rvdata2'), ['Save01.rvdata2']
check 'glob without the extension', Dir.glob('Save*'), ['Save01.rvdata2']
check 'Dir[]', Dir['Save*.rvdata2'], ['Save01.rvdata2']
found = []
Dir.glob('./Save*.rvdata2') { |name| found << name }
check 'glob with a block and "./"', found, ['./Save01.rvdata2']
check 'entries', Dir.entries('.').include?('Save01.rvdata2')
found = []
Dir.foreach('.') { |name| found << name }
check 'foreach', found.include?('Save01.rvdata2') && found.include?('Data')
check 'the engine\'s files are not listed', (Dir.entries('.') + Dir.entries('Save') + Dir.glob('*')).grep(/keybindings/), []
check 'the game\'s folders are still listed', Dir.glob('Data/*'), ['Data/Map001.rxdata']
check 'delete', File.delete('Save01.rvdata2'), 1
check 'deleted', [File.exist?('Save01.rvdata2'), disk("#{SAVES}/Save01.rvdata2")], [false, nil]
check 'delete what is not there', error { File.delete('Save01.rvdata2') }, Errno::ENOENT

# save_data / load_data.
save_data([1, 2], 'Save02.rxdata')
check 'save_data', disk("#{SAVES}/Save02.rxdata"), Marshal.dump([1, 2])
check 'load_data', load_data('Save02.rxdata'), [1, 2]
check 'Kernel.load_data', Kernel.load_data('Save02.rxdata'), [1, 2]
check 'load_data of the game', load_data('Data/Map001.rxdata', true), 'mapa'
check 'load_data of a missing save', error { load_data('Save99.rxdata') }, Errno::ENOENT

# Every way of naming it.
['./Save03.rxdata', '.\\Save03.rxdata', GAME + '/Save03.rxdata', 'Data/../Save03.rxdata',
 'Save/Save03.rxdata', 'Save\\Save03.rxdata', 'SaveData/Save03.rxdata', 'Save Data/Save03.rxdata'].each do |name|
  write(name, name)
  check "written as #{name}", disk("#{SAVES}/Save03.rxdata"), name
  check "read as #{name}", File.open(name, 'rb') { |f| f.read }, name
  File.delete(name)
end
write('Partida ñandú.rxdata', 'ñ')
check 'a name with accents', disk("#{SAVES}/Partida ñandú.rxdata"), 'ñ'

# The "Save" folder of the game is the save folder.
check 'the Save folder exists', [File.directory?('Save'), Dir.entries('Save').include?('Save02.rxdata')], [true, true]
check 'mkdir of the Save folder', error { Dir.mkdir('Save') }, nil
Dir.mkdir('Save/Ranura 1')
write('Save/Ranura 1/datos.txt', 'x')
check 'a folder inside it', disk("#{SAVES}/Ranura 1/datos.txt"), 'x'
check 'glob inside it', Dir.glob('Save/*/datos.txt'), ['Save/Ranura 1/datos.txt']
check 'glob of the Save folder', Dir.glob('Save/*.rxdata').include?('Save/Save02.rxdata')
Dir.chdir('Save') { write('Save04.rxdata', 'dentro') }
check 'after Dir.chdir("Save")', disk("#{SAVES}/Save04.rxdata"), 'dentro'

# Games also give that folder a name of their own.
['Guardar', 'guardado', 'Partidas', 'Partidas Guardadas', 'Saves', 'Saved Games', 'savegame', 'Save_Files',
 'Sauvegardes', 'Salvataggi'].each do |folder|
  Dir.mkdir(folder) unless File.exist?(folder)
  name = "#{folder}/Ranura1.rxdata"
  write(name, folder)
  check "#{folder}: the save goes to the save folder", [disk("#{SAVES}/Ranura1.rxdata"), disk("#{GAME}/#{name}")], [folder, nil]
  check "#{folder}: read back", [File.exist?(name), File.read(name), Dir.entries(folder).include?('Ranura1.rxdata')], [true, folder, true]
  check "#{folder}: glob", Dir.glob("#{folder}/Ranura1*"), [name]
  File.delete(name)
end
check 'a similar name is not the save folder', [FGplaySaveFolder.place('Guardarropa/lista.txt'), FGplaySaveFolder.place('Saveur/menu.txt'), FGplaySaveFolder.place('Data/Guardar/Map001.rxdata')], [nil, nil, nil] if defined?(FGplaySaveFolder)

# The thumbnail beside a save is loaded from where it went.
write('Save/1.cdat', 'miniatura')
check 'a thumbnail in the Save folder', Bitmap.new('Save/1.cdat').file, "#{SAVES}/1.cdat"
check 'named with "\\"', Bitmap.new('.\\Save\\1.cdat').file, "#{SAVES}/1.cdat"
check 'a picture that is not there', Bitmap.new('Save/2.cdat').file, 'Save/2.cdat'
check 'a picture of the game', Bitmap.new('Graphics/Pictures/Save').file, 'Graphics/Pictures/Save'
check 'a picture with a size', Bitmap.new(32, 32).file, 32

# What came with the game is read until the player has a save of their own.
check 'a save that comes with the game', File.open('Demo.rxdata', 'rb') { |f| f.read }, 'de fabrica'
write('Demo.rxdata', 'mia')
check 'the player\'s goes first', [File.read('Demo.rxdata'), disk("#{GAME}/Demo.rxdata")], ['mia', 'de fabrica']
check 'it is listed once', Dir.glob('Demo*'), ['Demo.rxdata']
File.delete('Demo.rxdata')
check 'deleting it does not bring back the other', File.exist?('Demo.rxdata'), false
write('Extra.rxdata', ' dos', 'ab')
check 'adding to one that comes with the game', disk("#{SAVES}/Extra.rxdata"), 'uno dos'
check 'the original stays', disk("#{GAME}/Extra.rxdata"), 'uno'

# The link up to build 37 left says which save the game was using.
check 'a linked save', File.read('Game.rxdata'), 'cuarenta horas'
write('Game.rxdata', 'cuarenta y una')
check 'keeps its place', [disk("#{SAVES}/Partida 1.rxdata"), disk("#{SAVES}/Game.rxdata")], ['cuarenta y una', nil]
write('Game.tmp', 'cuarenta y dos')
File.rename('Game.tmp', 'Game.rxdata')
check 'a save written apart and renamed', [disk("#{SAVES}/Partida 1.rxdata"), File.symlink?('Game.rxdata')], ['cuarenta y dos', true]

# rename between saves.
write('Save05.rxdata', 'cinco')
File.rename('Save05.rxdata', 'Save05.rxdata.bak')
check 'rename', [disk("#{SAVES}/Save05.rxdata"), disk("#{SAVES}/Save05.rxdata.bak")], [nil, 'cinco']

# Everything else stays where it was.
write('Opciones.ini', 'volumen')
write('Data/Cache.rxdata', 'cache')
check 'other files stay in the game', [disk("#{GAME}/Opciones.ini"), disk("#{GAME}/Data/Cache.rxdata")], %w[volumen cache]
write(SAVES + '/Directo.rxdata', 'directo')
check 'a full path to the save folder', disk("#{SAVES}/Directo.rxdata"), 'directo'
write(WORK_REAL + '/Save09.rxdata', 'fuera')
check 'a full path elsewhere', disk("#{WORK_REAL}/Save09.rxdata"), 'fuera'
check 'other names are not touched', [File.exist?('Data'), File.exist?('nada.png'), Dir.entries('Data').include?('Map001.rxdata')], [true, false, true]
check 'no save was left in the game', `/bin/ls "#{GAME}"`.split("\n").grep(/\ASave.*\./), []
