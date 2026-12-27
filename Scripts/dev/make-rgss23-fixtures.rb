#!/usr/bin/env ruby
# encoding: utf-8
# Generates two tiny synthetic games (no RTP, no copyrighted assets) to smoke
# test RPG Maker VX (RGSS2) and VX Ace (RGSS3) support:
#   <out>/RGSS2Smoke and <out>/RGSS3Smoke
# Usage: ruby Scripts/dev/make-rgss23-fixtures.rb <output-folder>
require 'fileutils'
require 'zlib'

out = ARGV[0] or abort("usage: #{$0} <output-folder>")

def game(root, library, scripts_name, title, code)
  FileUtils.mkdir_p(File.join(root, 'Data'))
  File.write(File.join(root, 'Game.ini'),
             "[Game]\r\nLibrary=#{library}\r\nScripts=Data\\#{scripts_name}\r\nTitle=#{title}\r\n")
  data = Marshal.dump([[1, 'Main', Zlib::Deflate.deflate(code)]])
  File.binwrite(File.join(root, 'Data', scripts_name), data)
end

body = lambda do |label, press|
  <<~RUBY
    screen = Sprite.new
    screen.bitmap = Bitmap.new(Graphics.width, Graphics.height)
    screen.bitmap.fill_rect(0, 0, Graphics.width, Graphics.height, Color.new(26, 32, 70))
    screen.bitmap.font.size = 26
    screen.bitmap.draw_text(0, 90, Graphics.width, 36, "FGplay · #{label}", 1)
    screen.bitmap.font.size = 20
    screen.bitmap.draw_text(0, 140, Graphics.width, 28, "Ruby " + RUBY_VERSION + " · " + Graphics.width.to_s + "x" + Graphics.height.to_s, 1)
    box = Sprite.new
    box.bitmap = Bitmap.new(48, 48)
    box.bitmap.fill_rect(0, 0, 48, 48, Color.new(80, 200, 140))
    box.x = Graphics.width / 2 - 24
    box.y = 230
    loop do
      Graphics.update
      Input.update
      box.x += 4 if Input.press?(#{press[:right]})
      box.x -= 4 if Input.press?(#{press[:left]})
      box.bitmap.fill_rect(0, 0, 48, 48, Color.new(240, 200, 60)) if Input.trigger?(#{press[:ok]})
    end
  RUBY
end

game(File.join(out, 'RGSS2Smoke'), 'RGSS202E.dll', 'Scripts.rvdata', 'FGplay RGSS2 Smoke',
     body.call('RPG Maker VX (RGSS2)', right: 'Input::RIGHT', left: 'Input::LEFT', ok: 'Input::C'))
game(File.join(out, 'RGSS3Smoke'), 'System\\RGSS301.dll', 'Scripts.rvdata2', 'FGplay RGSS3 Smoke',
     "rgss_main do\n" + body.call('RPG Maker VX Ace (RGSS3)', right: ':RIGHT', left: ':LEFT', ok: ':C') + "end\n")
# RGSS3 game that only works when the RPGVXAce RTP is available: it loads a
# windowskin it does not ship and shows it scaled.
rtp_game = File.join(out, 'RGSS3RTPSmoke')
game(rtp_game, 'System\\RGSS301.dll', 'Scripts.rvdata2', 'FGplay RGSS3 RTP Smoke', <<~RUBY)
  rgss_main do
    skin = Sprite.new
    skin.bitmap = Bitmap.new('Graphics/System/Window')
    skin.zoom_x = 2.0
    skin.zoom_y = 2.0
    skin.x = Graphics.width / 2 - skin.bitmap.width
    skin.y = 150
    label = Sprite.new
    label.bitmap = Bitmap.new(Graphics.width, 40)
    label.bitmap.draw_text(0, 0, Graphics.width, 40, 'RTP OK: Graphics/System/Window', 1)
    label.y = 80
    loop { Graphics.update; Input.update }
  end
RUBY
File.open(File.join(rtp_game, 'Game.ini'), 'a') { |f| f.write("RTP=RPGVXAce\r\n") }
# RGSS3 game that references files its download lacks: a sound effect
# (always skipped) and a picture (blank only with tolerantAssets=1).
game(File.join(out, 'RGSS3MissingSmoke'), 'System\\RGSS301.dll', 'Scripts.rvdata2', 'FGplay Missing Files Smoke', <<~RUBY)
  rgss_main do
    label = Sprite.new
    label.bitmap = Bitmap.new(Graphics.width, 40)
    Audio.se_play('Audio/SE/fgplay-missing-sound')
    label.bitmap.draw_text(0, 0, Graphics.width, 40, 'Sonido ausente: omitido', 1)
    label.y = 80
    picture = Sprite.new
    picture.bitmap = Bitmap.new('Graphics/Pictures/fgplay-missing-picture')
    second = Sprite.new
    second.bitmap = Bitmap.new(Graphics.width, 40)
    second.bitmap.draw_text(0, 0, Graphics.width, 40, 'Imagen ausente: en blanco', 1)
    second.y = 140
    loop { Graphics.update; Input.update }
  end
RUBY
# RGSS3 game drawing Japanese text with a Japanese system font name.
game(File.join(out, 'RGSS3CJKSmoke'), 'System\\RGSS301.dll', 'Scripts.rvdata2', 'FGplay CJK Smoke', <<~RUBY)
  rgss_main do
    text = Sprite.new
    text.bitmap = Bitmap.new(Graphics.width, Graphics.height)
    text.bitmap.font.name = ['MS Gothic']
    text.bitmap.font.size = 30
    text.bitmap.draw_text(0, 120, Graphics.width, 40, 'こんにちは、冒険者！', 1)
    text.bitmap.draw_text(0, 180, Graphics.width, 40, '你好 · 안녕하세요 · Ñandú', 1)
    loop { Graphics.update; Input.update }
  end
RUBY
puts "Wrote #{out}/RGSS2Smoke, RGSS3Smoke, RGSS3RTPSmoke, RGSS3MissingSmoke and RGSS3CJKSmoke"
