#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
fixture_root=${1:-"$repo_root/.build/ios-engine/Fixtures/RGSS1Smoke"}

rm -rf "$fixture_root"
mkdir -p "$fixture_root/Data" "$fixture_root/Audio/SE"

cat > "$fixture_root/Game.ini" <<'EOF'
[Game]
Library=RGSS102E.dll
Scripts=Data/Scripts.rxdata
Title=RPGMR iOS RGSS1 Smoke
RTP1=
RTP2=
RTP3=
EOF

ruby -rzlib -e '
  output, wav = ARGV
  source = <<~RUBY
    $stdout.sync = true
    puts "RPGMR_FIXTURE_BOOT"

    background = Bitmap.new(640, 480)
    background.fill_rect(0, 0, 640, 480, Color.new(18, 24, 42))
    background.fill_rect(28, 28, 584, 424, Color.new(35, 48, 78))
    background.font.size = 32
    background.font.color = Color.new(245, 248, 255)
    background.draw_text(48, 56, 544, 48, "FGplay · iOS")
    background.font.size = 20
    background.font.color = Color.new(170, 210, 255)
    background.draw_text(48, 112, 544, 36, "RGSS1 + Ruby 1.8 + ANGLE/Metal + OpenAL")
    background.font.size = 18
    background.font.color = Color.new(230, 235, 245)
    background.draw_text(48, 362, 544, 32, "Pulsa los controles táctiles para validar la entrada")
    background.font.size = 16
    background.font.color = Color.new(255, 155, 220)
    background.draw_text(48, 398, 544, 28, "Toque directo: marcador magenta en coordenadas RGSS")

    sprite = Sprite.new
    sprite.bitmap = background
    marker = Sprite.new
    marker.bitmap = Bitmap.new(64, 64)
    marker.bitmap.fill_rect(0, 0, 64, 64, Color.new(91, 214, 154))
    marker.x = 64
    marker.y = 206

    direct_marker = Sprite.new
    direct_marker.bitmap = Bitmap.new(48, 48)
    direct_marker.bitmap.fill_rect(0, 0, 48, 48, Color.new(255, 32, 190))
    direct_marker.bitmap.fill_rect(6, 20, 36, 8, Color.new(255, 245, 255))
    direct_marker.bitmap.fill_rect(20, 6, 8, 36, Color.new(255, 245, 255))
    direct_marker.visible = false
    direct_marker.z = 999

    begin
      Audio.se_play("Audio/SE/fixture", 70, 100)
    rescue Exception => e
      puts "RPGMR_FIXTURE_AUDIO_ERROR=\#{e.class}:\#{e.message}"
    end

    pressed = false
    direct_seen = false
    direct_x = nil
    direct_y = nil
    mouse_left =
      if Input.const_defined?("MOUSELEFT")
        Input.const_get("MOUSELEFT")
      else
        nil
      end
    frame_limit = (ENV["RPGMR_FIXTURE_FRAMES"] || "1200").to_i
    frame_limit = 1200 if frame_limit <= 0
    frame_limit.times do |frame|
      Graphics.update
      Input.update
      marker.x = 64 + ((frame * 3) % 448)
      marker.opacity = 150 + ((frame * 5) % 105)
      if Input.press?(Input::C) || Input.press?(Input::B) ||
          Input.press?(Input::UP) || Input.press?(Input::DOWN) ||
          Input.press?(Input::LEFT) || Input.press?(Input::RIGHT)
        pressed = true
        marker.bitmap.fill_rect(0, 0, 64, 64, Color.new(255, 190, 74))
      end
      direct_pressed =
        mouse_left &&
        (Input.press?(mouse_left) || Input.trigger?(mouse_left))
      direct_seen = true if direct_pressed
      if direct_seen
        next_direct_x = Input.mouse_x
        next_direct_y = Input.mouse_y
        if direct_x != next_direct_x || direct_y != next_direct_y
          direct_x = next_direct_x
          direct_y = next_direct_y
          direct_marker.x = [[direct_x - 24, 0].max, 592].min
          direct_marker.y = [[direct_y - 24, 0].max, 432].min
          direct_marker.visible = true
          puts "RPGMR_FIXTURE_DIRECT_TOUCH x=\#{direct_x} y=\#{direct_y}"
        end
      end
      puts "RPGMR_FIXTURE_FRAME=\#{frame}" if frame == 1 || frame == 300 || frame == 900 || frame == 1800
    end
    puts "RPGMR_FIXTURE_INPUT=\#{pressed ? "seen" : "not-seen"}"
    puts "RPGMR_FIXTURE_DIRECT_TOUCH=\#{direct_seen ? "seen" : "not-seen"}"
    puts "RPGMR_FIXTURE_COMPLETE"
  RUBY
  # RPG Maker XP and the desktop ruby18 helper consume Ruby 1.8 Marshal
  # records. Modern Ruby wraps UTF-8 strings in an encoding IVAR (`I"`),
  # which Ruby 1.8 cannot decode and leaves the helper alive before its first
  # frame. Binary strings serialize as the original plain 4.8 record and
  # remain accepted by the mobile Ruby 3.1 path.
  scripts = [[
    0,
    "Main".b,
    Zlib::Deflate.deflate(source.b)
  ]]
  File.binwrite(output, Marshal.dump(scripts))

  sample_rate = 22_050
  sample_count = sample_rate / 5
  pcm = (0...sample_count).map do |index|
    envelope = 1.0 - index.fdiv(sample_count)
    value = Math.sin(2.0 * Math::PI * 660.0 * index / sample_rate) * envelope
    [(value * 8_000).round].pack("s<")
  end.join
  header = "RIFF" + [36 + pcm.bytesize].pack("V") + "WAVEfmt " +
    [16, 1, 1, sample_rate, sample_rate * 2, 2, 16].pack("VvvVVvv") +
    "data" + [pcm.bytesize].pack("V")
  File.binwrite(wav, header + pcm)
' "$fixture_root/Data/Scripts.rxdata" "$fixture_root/Audio/SE/fixture.wav"

echo "Fixture RGSS real creado en $fixture_root"
