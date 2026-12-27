#!/usr/bin/env ruby
# Unit tests for MKXPSaveFS save-path remapping in platform_compat.rb.
# Run: ruby mkxp-z-apple-mobile/tools/test_save_fs.rb

TOOLS_DIR = File.dirname(File.expand_path(__FILE__))
ROOT = File.expand_path('..', TOOLS_DIR)
WORK = File.expand_path('test_save_fs_workspace', TOOLS_DIR)
USERDATA = File.join(WORK, 'UserData')
GAME = File.join(WORK, 'Game')

# The engine's own Rubies are packaged without fileutils.
def make_dirs(path)
  return if File.directory?(path)

  make_dirs(File.dirname(path))
  Dir.mkdir(path)
end

def remove_tree_unfiltered(path)
  exists = begin
    File.send(:_mkxp_orig_exist, path)
  rescue NoMethodError
    File.exist?(path)
  end
  return unless exists || File.symlink?(path)

  directory = begin
    FileTest.send(:_mkxp_orig_directory, path)
  rescue NoMethodError
    File.directory?(path)
  end
  if File.symlink?(path) || !directory
    File.unlink(path)
    return
  end

  entries = begin
    directory = Dir.send(:_mkxp_orig_new, path)
    raw_entries = []
    begin
      directory.send(:_mkxp_orig_each) { |entry| raw_entries << entry }
    ensure
      directory.close
    end
    raw_entries
  rescue NoMethodError
    Dir.entries(path)
  end
  entries.each do |entry|
    next if entry == '.' || entry == '..'

    remove_tree_unfiltered(File.join(path, entry))
  end
  Dir.rmdir(path)
end

at_exit { remove_tree_unfiltered(WORK) }

def reset_workspace!
  remove_tree_unfiltered(WORK)
  make_dirs(USERDATA)
  make_dirs(GAME)
end

# The engine's own: it only remembers which file it was asked for.
class Bitmap
  attr_reader :file

  def initialize(*args)
    @file = args[0]
  end
end

def load_platform_compat!
  reset_workspace!
  Object.send(:remove_const, :System) if defined?(System)
  Object.const_set(:System, Module.new do
    # The engine gives the folder with its final separator, as SDL does.
    def self.data_directory
      "#{USERDATA}/"
    end

    def self.puts(*args)
      Kernel.puts(*args)
    end
  end)
  unless Kernel.method_defined?(:load_data)
    Kernel.module_eval do
      def load_data(_path, *_args); end
      def save_data(_obj, _path, *_args); end
    end
  end
  load File.join(ROOT, 'scripts', 'preload', 'platform_compat.rb')
end

def assert_eq(actual, expected, label)
  return if actual == expected

  warn "FAIL: #{label}\n  expected: #{expected.inspect}\n  actual:   #{actual.inspect}"
  exit 1
end

def assert_true(value, label)
  assert_eq(value, true, label)
end

def assert_false(value, label)
  assert_eq(value, false, label)
end

def write_file(path, contents)
  File.open(path, 'wb') { |file| file.write(contents) }
end

load_platform_compat!

base = MKXPSaveFS.root
assert_eq(base, USERDATA, 'root')

assert_eq(
  MKXPSaveFS.path_for('Save01.rvdata2'),
  File.join(USERDATA, 'Save01.rvdata2'),
  'bare save filename'
)
assert_eq(
  MKXPSaveFS.path_for('Save/Save01.rvdata2'),
  File.join(USERDATA, 'Save01.rvdata2'),
  'Save/ prefix flatten'
)
assert_eq(
  MKXPSaveFS.path_for('Save Data/Save01.rvdata2'),
  File.join(USERDATA, 'Save01.rvdata2'),
  'Save Data/ prefix flatten'
)
assert_eq(
  MKXPSaveFS.path_for('Save\\Save01.rvdata2'),
  File.join(USERDATA, 'Save01.rvdata2'),
  'backslash path'
)
assert_eq(
  MKXPSaveFS.path_for('./Game.rxdata'),
  File.join(USERDATA, 'Game.rxdata'),
  'current-directory save filename'
)
assert_eq(
  MKXPSaveFS.path_for('.\\Game.rxdata'),
  File.join(USERDATA, 'Game.rxdata'),
  'Windows current-directory save filename'
)
assert_eq(
  MKXPSaveFS.path_for('./Save/Game.rxdata'),
  File.join(USERDATA, 'Game.rxdata'),
  'current-directory Save prefix flatten'
)
assert_eq(
  MKXPSaveFS.path_for('../Game.rxdata'),
  '../Game.rxdata',
  'parent traversal is never remapped'
)
begin
  MKXPSaveFS.path_for('Save Data/../Data/System.rxdata')
  warn 'FAIL: Save Data parent traversal was accepted'
  exit 1
rescue MKXPSaveFS::UnsafeSavePathError
end
# RTP.getSaveFolder + "/updater.log", with a folder that already ends in "/".
# Windows reads a repeated separator as one.
assert_eq(MKXPSaveFS.path_for('Save Data//updater.log'), File.join(USERDATA, 'updater.log'), 'repeated separator')
assert_eq(MKXPSaveFS.path_for('.\\Save\\\\Slot//Game.rxdata'), File.join(USERDATA, 'Slot/Game.rxdata'),
          'repeated Windows separators')
assert_eq(MKXPSaveFS.glob_for('Save Data//*.rxdata'), File.join(USERDATA, '*.rxdata'), 'repeated separator in a glob')
assert_eq(MKXPSaveFS.path_for(USERDATA + '//Save/Game.rxdata'), MKXPSaveFS.path_for(USERDATA + '/Save/Game.rxdata'),
          'a repeated separator means the same file in an absolute path')
['Save Data//../Data/System.rxdata', 'Save//..//..//Game.ini', 'Save/.//Game.rxdata'].each do |path|
  begin
    MKXPSaveFS.path_for(path)
    warn "FAIL: #{path} was accepted"
    exit 1
  rescue MKXPSaveFS::UnsafeSavePathError
  end
end
begin
  MKXPSaveFS.glob_for('Save Data/../*')
  warn 'FAIL: Save Data parent traversal glob was accepted'
  exit 1
rescue MKXPSaveFS::UnsafeSavePathError
end
assert_eq(MKXPSaveFS.path_for('Save'), USERDATA, 'save directory')

# Exercise the real File hooks used by Pokemon Essentials. Africanvs builds
# its save path from pwd=".", so these operations must never create a sidecar
# beside the imported game.
Dir.chdir(GAME) do
  File.open('Save Data//updater.log', 'wb') { |file| file.write('log') }
  assert_true(File.file?(File.join(USERDATA, 'updater.log')), 'the log lands in UserData')
  assert_true(File.exist?('Save Data//updater.log'), 'and is found with the same path')
  File.delete('Save Data//updater.log')
  File.open('./Game.rxdata', 'wb') { |file| file.write('new-progress') }
  assert_eq(
    File.open('./Game.rxdata', 'rb') { |file| file.read },
    'new-progress',
    'current-directory File.open round trip'
  )
  assert_true(FileTest.exist?('./Game.rxdata'), 'current-directory FileTest lookup')
  assert_false(File._mkxp_orig_exist('./Game.rxdata'), 'no game-root save sidecar')

  File.rename('./Game.rxdata', './Game.rxdata.bak')
  assert_true(File.exist?('./Game.rxdata.bak'), 'current-directory backup rename')
  assert_false(File._mkxp_orig_exist('./Game.rxdata.bak'), 'no game-root backup sidecar')
  File.rename('./Game.rxdata.bak', './Game.rxdata')

  File.open('./Save/Save04.rxdata', 'wb') { |file| file.write('slot-four') }
  assert_true(
    Dir.glob('./Save/*.rxdata').include?('Save/Save04.rxdata'),
    'current-directory save glob'
  )
  assert_false(File._mkxp_orig_exist('./Save/Save04.rxdata'), 'no nested game-root sidecar')

  File.delete('./Game.rxdata')
  assert_false(File.exist?('./Game.rxdata'), 'current-directory delete')
end

twice = MKXPSaveFS.path_for(MKXPSaveFS.path_for('Save/Save01.rvdata2'))
assert_eq(twice, File.join(USERDATA, 'Save01.rvdata2'), 'idempotent path_for')

assert_eq(MKXPSaveFS.path_for('Data/Map001.rvdata2'), 'Data/Map001.rvdata2', 'non-save passthrough')
assert_eq(MKXPSaveFS.path_for('/etc/passwd'), '/etc/passwd', 'absolute passthrough')

write_file(File.join(USERDATA, 'Save01.rvdata2'), 'x')
assert_eq(
  MKXPSaveFS.glob_for('Save Data/*.rvdata2'),
  File.join(USERDATA, '*.rvdata2'),
  'glob remap tail'
)
globbed = MKXPSaveFS.normalize_glob_results(
  [File.join(USERDATA, 'Save01.rvdata2')],
  'Save Data/*.rvdata2'
)
assert_eq(globbed, ['Save Data/Save01.rvdata2'], 'glob prefix echo')

make_dirs(File.join(GAME, 'Save'))
shipped = File.join(GAME, 'Save', 'Save02.rvdata2')
write_file(shipped, 'shipped')
Dir.chdir(GAME) do
  assert_eq(
    MKXPSaveFS.path_for('Save/Save02.rvdata2'),
    File.join(USERDATA, 'Save02.rvdata2'),
    'explicit Save path never falls back to game directory'
  )
end

write_file(File.join(USERDATA, 'keybindings.mkxp3'), '')
write_file(File.join(USERDATA, 'Save03.rvdata2'), 'x')
make_dirs(File.join(USERDATA, 'Where Love Lies'))
write_file(File.join(USERDATA, 'Where Love Lies', 'Game.rxdata'), 'x')
entries = MKXPSaveFS.filter_dir_entries(Dir.entries(USERDATA))
assert_false(entries.include?('keybindings.mkxp3'), 'engine file filtered')
assert_true(entries.include?('Save03.rvdata2'), 'save file kept')

assert_true(File.exist?('Save01.rvdata2'), 'File.exist? remapped')
assert_true(FileTest.exist?('Save01.rvdata2'), 'FileTest.exist? remapped')
assert_true(Dir.exist?('Save'), 'Dir.exist? save folder')
opened_save_dir = Dir.open('Save Data')
assert_true(opened_save_dir.is_a?(Dir), 'Dir.open Save Data remapped')
opened_save_dir.close
constructed_save_dir = Dir.new('Save Data/')
assert_true(constructed_save_dir.is_a?(Dir), 'Dir.new Save Data remapped')
assert_eq(
  File.expand_path(constructed_save_dir.path),
  File.expand_path(USERDATA),
  'Dir.new targets canonical UserData'
)
constructed_entries = constructed_save_dir.to_a
assert_true(
  constructed_entries.include?('Save03.rvdata2'),
  'Dir.new enumeration keeps save file'
)
assert_false(
  constructed_entries.include?('keybindings.mkxp3'),
  'Dir.new enumeration filters engine file'
)
if constructed_save_dir.respond_to?(:children)
  constructed_save_dir.rewind
  assert_true(
    constructed_save_dir.children.include?('Save03.rvdata2'),
    'Dir.new children keeps save file'
  )
  assert_false(
    constructed_save_dir.children.include?('keybindings.mkxp3'),
    'Dir.new children filters engine file'
  )
end
constructed_save_dir.close
if RUBY_VERSION >= '2.7'
  keyword_dir = eval("Dir.new('Save Data', encoding: Encoding::UTF_8)")
  assert_true(keyword_dir.is_a?(Dir), 'Dir.new preserves Ruby 3 encoding keyword')
  keyword_dir.close
  keyword_children = eval("Dir.children('Save Data', encoding: Encoding::UTF_8)")
  assert_true(
    keyword_children.include?('Save03.rvdata2'),
    'Dir.children preserves Ruby 3 encoding keyword'
  )
end
if Dir.respond_to?(:children)
  children = Dir.children('Save Data')
  assert_true(children.include?('Save03.rvdata2'), 'Dir.children save file kept')
  assert_false(children.include?('keybindings.mkxp3'), 'Dir.children engine file filtered')
end
if Dir.respond_to?(:each_child)
  children = Dir.each_child('Save Data').to_a
  assert_true(children.include?('Save03.rvdata2'), 'Dir.each_child save file kept')
  assert_false(children.include?('keybindings.mkxp3'), 'Dir.each_child engine file filtered')
  nested_children = Dir.each_child('Save Data/Where Love Lies').to_a
  assert_true(nested_children.include?('Game.rxdata'), 'Dir.each_child nested save directory remapped')
end

Dir.chdir(GAME) do
  assert_eq(Dir.mkdir('Save'), 0, 'Dir.mkdir Save no-op')
  assert_false(Dir.exist?('Save Data/New Slot'), 'nested save directory starts absent')
  assert_eq(Dir.mkdir('Save Data/New Slot'), 0, 'nested save directory is created in UserData')
  assert_true(Dir.exist?('Save Data/New Slot'), 'nested save directory exists after mkdir')
end

linked_game = File.join(USERDATA, 'Linked Game')
File.symlink(GAME, linked_game)
begin
  Dir.new('Save Data/Linked Game')
  warn 'FAIL: Dir.new accepted a symlink inside UserData'
  exit 1
rescue MKXPSaveFS::UnsafeSavePathError
end

File.unlink(linked_game)
remove_tree_unfiltered(USERDATA)
assert_false(File.exist?(USERDATA), 'fixture removed canonical UserData root')
recreated_save_dir = Dir.new('SaveData')
assert_true(File.directory?(USERDATA), 'Dir.new recreates canonical UserData root')
recreated_save_dir.close

# Windows separators outside the save folders: ENV['TEMP'] + "\\name".
temp = File.join(WORK, 'Temp')
make_dirs(temp)
write_file(File.join(temp, 'tempscreen.bmp'), 'BM')
shot = temp + '\\tempscreen.bmp'
assert_true(File.exist?(shot), 'backslash path finds the file')
assert_true(FileTest.exist?(shot), 'FileTest reads a backslash path')
assert_eq(File.open(shot, 'rb') { |file| file.read }, 'BM', 'File.open reads a backslash path')
File.delete(shot)
assert_false(File.exist?(File.join(temp, 'tempscreen.bmp')), 'File.delete removes the file')
write_file(temp + '\\note.txt', 'hola')
assert_true(File.exist?(File.join(temp, 'note.txt')), 'a backslash write lands in the folder')
assert_true(Dir.exist?(WORK + '\\Temp'), 'Dir.exist? reads a backslash path')
assert_true(Dir.entries(WORK + '\\Temp').include?('note.txt'), 'Dir.entries reads a backslash path')
Dir.mkdir(temp + '\\Cache')
assert_true(File.directory?(File.join(temp, 'Cache')), 'Dir.mkdir creates the real folder')
legacy = temp + '\\legacy.txt'
File.send(:_mkxp_orig_open, legacy, 'wb') { |file| file.write('old') }
assert_eq(File.open(legacy, 'rb') { |file| file.read }, 'old', 'an existing literal backslash name keeps working')

# A capture written to TEMP is served back while the file is unchanged.
capture = Object.new
def capture.disposed?
  @disposed == true
end

def capture.dispose
  @disposed = true
end
write_file(File.join(temp, 'shot.bmp'), 'BM')
FGplayWrittenBitmaps.remember(MKXPSaveFS.windows_path(temp + '\\shot.bmp'), capture)
assert_true(FGplayWrittenBitmaps.lookup(temp + '//shot.bmp').equal?(capture), 'written capture is served back')
assert_eq(FGplayWrittenBitmaps.lookup(File.join(temp, 'other.bmp')), nil, 'other files are not served')
write_file(File.join(temp, 'shot.bmp'), 'BM rewritten')
assert_eq(FGplayWrittenBitmaps.lookup(File.join(temp, 'shot.bmp')), nil, 'a rewritten file is not served')
FGplayWrittenBitmaps.forget
assert_true(capture.disposed?, 'forget disposes the capture')

# Essentials 21 joins the data directory and the file name as they come;
# Essentials 19 puts a "/" between them. Both are the same save.
directory = System.data_directory
assert_eq(MKXPSaveFS.path_for(directory + 'Game.rxdata'), File.join(USERDATA, 'Game.rxdata'), 'DIRECTORY + name')
assert_eq(MKXPSaveFS.path_for(directory + '/Game.rxdata'), File.join(USERDATA, 'Game.rxdata'), 'data_directory + /name')
assert_eq(MKXPSaveFS.path_for(directory + '/Save/Game.rxdata'), File.join(USERDATA, 'Game.rxdata'),
          'data_directory + /Save/name flattens as before')
assert_eq(MKXPSaveFS.path_for(directory + 'Save Data\\\\Game.rxdata'), File.join(USERDATA, 'Game.rxdata'),
          'a doubled backslash is one separator')
write_file(directory + 'Slot.rxdata', 'slot')
assert_eq(File.open(File.join(USERDATA, 'Slot.rxdata'), 'rb') { |file| file.read }, 'slot', 'the save lands inside UserData')
assert_eq(Dir.glob(File.join(WORK, 'UserData?*')), [], 'nothing is written beside UserData')
assert_eq(ENV['APPDATA'], USERDATA, 'APPDATA has no final separator, as on Windows')

# The thumbnail a game writes beside a save is loaded from where it went.
write_file('Save/1.cdat', 'thumbnail')
assert_eq(Bitmap.new('Save/1.cdat').file, File.join(USERDATA, '1.cdat'), 'a thumbnail in the Save folder')
assert_eq(Bitmap.new('.\\Save\\1.cdat').file, File.join(USERDATA, '1.cdat'), 'a thumbnail named with backslashes')
assert_eq(Bitmap.new('Save/2.cdat').file, 'Save/2.cdat', 'a picture that is not in UserData')
assert_eq(Bitmap.new('Graphics/Pictures/Save').file, 'Graphics/Pictures/Save', 'a picture of the game')
assert_eq(Bitmap.new(32, 32).file, 32, 'a picture with a size')

# What a save that was cut short leaves behind is not a save.
write_file(File.join(USERDATA, '.Slot.rxdata.fgplay-tmp'), 'half')
assert_false(Dir.entries('Save').include?('.Slot.rxdata.fgplay-tmp'), 'an unfinished save is not listed')

# Games also give that folder a name of their own ("Guardar", "Partidas",
# "Saves"). It is the save folder too: left beside the game, its saves would
# have no copies and would not reach iCloud.
make_dirs(USERDATA)
def on_disk?(path)
  File.send(:_mkxp_orig_exist, path)
end
['Guardar', 'guardado', 'Partidas', 'Partidas Guardadas', 'Saves', 'Saved Games', 'savegame', 'Save_Files',
 'Sauvegardes', 'Salvataggi'].each do |folder|
  Dir.chdir(GAME) do
    Dir.mkdir(folder) unless File.exist?(folder)
    name = "#{folder}/Ranura1.rxdata"
    File.open(name, 'wb') { |file| file.write(folder) }
    assert_true(on_disk?(File.join(USERDATA, 'Ranura1.rxdata')), "#{folder}: the save lands in UserData")
    assert_false(on_disk?(File.join(GAME, folder)), "#{folder}: nothing is left beside the game")
    assert_true(File.exist?(name) && FileTest.exist?(name) && File.file?(name), "#{folder}: the save is found")
    assert_eq(File.open(name, 'rb') { |file| file.read }, folder, "#{folder}: File.open reads it back")
    assert_eq(File.read(name), folder, "#{folder}: File.read reads it back")
    assert_eq(IO.readlines(name), [folder], "#{folder}: IO.readlines reads it back")
    assert_eq(File.stat(name).size, folder.length, "#{folder}: File.stat")
    assert_eq(Dir.glob("#{folder}/*.rxdata").include?(name), true, "#{folder}: glob")
    assert_true(Dir.entries(folder).include?('Ranura1.rxdata'), "#{folder}: entries")
    Dir.chdir(folder) { File.open('Ranura2.rxdata', 'wb') { |file| file.write('dos') } }
    assert_true(File.exist?("#{folder}/Ranura2.rxdata"), "#{folder}: a save written after Dir.chdir")
    File.rename(name, name + '.bak')
    assert_true(on_disk?(File.join(USERDATA, 'Ranura1.rxdata.bak')), "#{folder}: rename")
    File.delete(name + '.bak', "#{folder}/Ranura2.rxdata")
    assert_false(File.exist?(name + '.bak'), "#{folder}: delete")
  end
end

# What the game brings inside that folder can still be read.
make_dirs(File.join(GAME, 'Partidas'))
write_file(File.join(GAME, 'Partidas', 'plantilla.txt'), 'del juego')
Dir.chdir(GAME) do
  assert_eq(File.open('Partidas/plantilla.txt', 'rb') { |file| file.read }, 'del juego', 'a file that comes with the game')
  assert_eq(File.read('Partidas/plantilla.txt'), 'del juego', 'and read at once')
end
['Guardarropa/lista.txt', 'Saveur/menu.txt', 'Partidazo/x.txt', 'Data/Guardar/Map001.rxdata', 'Guardar/../Game.ini'].each do |path|
  assert_eq(MKXPSaveFS.path_for(path), path, "#{path} is not a save")
end

puts 'OK: test_save_fs.rb passed'
