#!/usr/bin/env ruby
# encoding: utf-8
# Generates three tiny synthetic games (no RTP, no copyrighted assets) that save
# and load in every ordinary way and write down what happened:
#   <out>/GuardadosXP, <out>/GuardadosVX and <out>/GuardadosAce
# Each run checks the saves of the previous one first, then saves again, and
# leaves informe.txt in the folder the engine gives the game for its data. The
# game closes by itself after a few seconds.
# Usage: ruby Scripts/dev/make-save-fixtures.rb <output-folder>
require 'fileutils'
require 'zlib'

out = ARGV[0] or abort("usage: #{$0} <output-folder>")

def game(root, library, scripts_name, title, code)
  FileUtils.mkdir_p(File.join(root, 'Data'))
  File.open(File.join(root, 'Game.ini'), 'wb') do |f|
    f.write("[Game]\r\nLibrary=#{library}\r\nScripts=Data\\#{scripts_name}\r\nTitle=#{title}\r\n")
  end
  data = Marshal.dump([[1, 'Main', Zlib::Deflate.deflate(code)]])
  File.open(File.join(root, 'Data', scripts_name), 'wb') { |f| f.write(data) }
end

# Written for Ruby 1.8 too. `EXT` is the extension of each engine's saves.
body = lambda do |ext|
  <<~RUBY
    EXT = '#{ext}'
    $lines = []
    def note(what)
      result = begin
        yield.inspect
      rescue Exception => e
        'ERROR ' + e.class.to_s + ': ' + e.message.to_s[0, 160]
      end
      $lines << what + ' = ' + result
    end
    def read(path)
      File.open(path, 'rb') { |f| Marshal.load(f) }
    end
    dir = System.data_directory.to_s
    slot = 'Save01.' + EXT
    direct = 'Save02.' + EXT
    joined = 'Save03.' + EXT
    broken = 'Save04.' + EXT

    # What the previous run left, as "Continue" does.
    note('previous save_data -> exist') { File.exist?(slot) }
    note('previous save_data -> load_data') { load_data(slot) }
    note('previous File.open -> exist') { FileTest.exist?(direct) }
    note('previous File.open -> File.open') { read(direct) }
    note('previous DIRECTORY + name -> File.open') { read(dir + joined) }
    note('previous glob') { Dir.glob('Save*.' + EXT).sort }

    turn = (begin; load_data(slot); rescue Exception; nil; end) ||
           (begin; read(slot); rescue Exception; nil; end) || ['turno', 0]
    turn = ['turno', turn[1].to_i + 1]
    note('save_data') { save_data(turn, slot); 'saved' }
    note('load_data') { load_data(slot) }
    note('load_data of a missing save') { load_data('Save99.' + EXT) }
    note('File.open wb') { File.open(direct, 'wb') { |f| Marshal.dump(turn, f) }; read(direct) }
    note('DIRECTORY + name') { save_data(turn, dir + joined); File.exist?(dir + joined) }
    note('save_data that fails') do
      save_data(['good', turn], broken)
      begin
        save_data(['bad', proc { }], broken)
        'did not fail'
      rescue TypeError
        begin
          read(broken)
        rescue Exception => e
          'PREVIOUS SAVE LOST (' + File.size(broken).to_s + ' bytes)'
        end
      end
    end
    note('File.delete') { File.delete(broken); File.exist?(broken) }
    note('mtime') { File.mtime(slot).is_a?(Time) }
    note('data directory') { dir }
    note('working directory') { Dir.pwd }
    File.open(File.join(dir, 'informe.txt'), 'wb') { |f| f.write($lines.join("\\n") + "\\n") }

    screen = Sprite.new
    screen.bitmap = Bitmap.new(544, 416)
    screen.bitmap.fill_rect(0, 0, 544, 416, Color.new(26, 32, 70))
    screen.bitmap.font.size = 24
    screen.bitmap.draw_text(0, 180, 544, 36, turn.join(' '), 1)
    180.times { Graphics.update; Input.update }
  RUBY
end

game(File.join(out, 'GuardadosXP'), 'RGSS102E.dll', 'Scripts.rxdata', 'Guardados XP', body.call('rxdata'))
game(File.join(out, 'GuardadosVX'), 'RGSS202E.dll', 'Scripts.rvdata', 'Guardados VX', body.call('rvdata'))
game(File.join(out, 'GuardadosAce'), 'System\\RGSS301.dll', 'Scripts.rvdata2', 'Guardados Ace',
     "rgss_main do\n" + body.call('rvdata2') + "end\n")
puts "Games in #{out}"
