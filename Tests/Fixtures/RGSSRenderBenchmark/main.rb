# Ruby 1.8-compatible deterministic RGSS render workload. No game assets/saves.
require 'zlib'
$stdout.sync = true
raise 'Native monotonic clock required' unless System.respond_to?(:uptime)
raise 'Native framebuffer readback required' unless Graphics.respond_to?(:snap_to_bitmap)
output = RPGMRRenderBenchmarkConfig::OUTPUT
raise 'Dedicated benchmark output required' if !output || output.empty?
workload = RPGMRRenderBenchmarkConfig::WORKLOAD
raise 'Unknown benchmark workload' unless ['steady', 'stall'].include?(workload)
sprite_count = workload == 'stall' ? 8 : 500
Graphics.resize_screen(640, 480)
Input.text_input = false if Input.respond_to?(:text_input=)
textures = []
sprites = []
begin
  background = Bitmap.new(640, 480)
  background.fill_rect(0, 0, 640, 480, Color.new(12, 20, 36, 255))
  textures << background
  backdrop = Sprite.new
  backdrop.bitmap = background
  backdrop.z = -1
  sprites << backdrop
  8.times do |i|
    bitmap = Bitmap.new(24, 24)
    bitmap.fill_rect(0, 0, 24, 24, Color.new(31 + i * 27, 213 - i * 19, 61 + i * 21, 255))
    bitmap.fill_rect(4, 4, 8, 8, Color.new(220 - i * 15, 20 + i * 21, 141 - i * 13, 192))
    textures << bitmap
  end
  # Renderer workload uses 500 sprites; recovery workload uses eight.
  # Avoid explicit scene allocations inside the measured loop.
  sprite_count.times do |i|
    s = Sprite.new
    s.bitmap = textures[1 + i % 8]
    s.opacity = i % 3 == 0 ? 192 : 255
    s.z = i % 7
    sprites << s
  end
  puts "RPGMR_RENDER_BENCH_BOOT schema=1 workload=#{workload} sprites=#{sprite_count} textures=8 rates=40,50,60 warmup_ticks=120 measured_ticks=1200"
  [40, 50, 60].each do |rate|
    Graphics.frame_rate = rate
    phase_start = System.uptime
    measurement_start = nil
    frame_begin = nil
    controlled_stalls = []
    1320.times do |tick|
      if tick == 120
        frame_begin = Graphics.frame_count
        measurement_start = System.uptime
        puts "RPGMR_RENDER_BENCH_MEASURE rate=#{rate} begin=#{measurement_start} tick=#{tick}"
      end
      # The same exact trajectory in each rate segment, independent of wall time.
      sprite_count.times do |i|
        s = sprites[i + 1]
        s.x = ((i % 32) * 20 + tick * (1 + i % 3)) % 640 - 12
        s.y = ((i / 32) * 26 + tick * (i % 2)) % 480 - 12
      end
      # Deliberate outside-Graphics wall-clock stall; never infer this is GC/GPU.
      if workload == 'stall' && tick >= 120 && (tick - 119) % 120 == 0
        before_stall = System.uptime
        sleep(0.080)
        controlled_stalls << [tick, before_stall, System.uptime]
      end
      Input.update
      Graphics.update
    end
    measurement_end = System.uptime
    frame_end = Graphics.frame_count
    puts "RPGMR_RENDER_BENCH_TIMING rate=#{rate} begin=#{measurement_start} end=#{measurement_end} measured_ticks=1200 elapsed=#{measurement_end - measurement_start} phase_begin=#{phase_start} frame_begin=#{frame_begin} frame_end=#{frame_end}"
    controlled_stalls.each do |stall|
      puts "RPGMR_RENDER_BENCH_STALL rate=#{rate} tick=#{stall[0]} begin=#{stall[1]} end=#{stall[2]} requested_ms=80"
    end
    # Readback/hash/file IO occurs AFTER the measured segment; exclude from stats.
    image = Graphics.snap_to_bitmap
    raw = image.raw_data
    stem = File.join(output, "frame-#{rate}")
    File.open(stem + '.rgba', 'wb') { |f| f.write(raw) }
    image.to_file(stem + '.png')
    puts "RPGMR_RENDER_BENCH_IMAGE rate=#{rate} width=#{image.width} height=#{image.height} bytes=#{raw.length} crc32=#{Zlib.crc32(raw)}"
    image.dispose
  end
  puts 'RPGMR_RENDER_BENCH_COMPLETE measured_ticks=3600 total_ticks=3960'
ensure
  sprites.reverse_each { |s| s.dispose unless s.disposed? }
  textures.reverse_each { |b| b.dispose unless b.disposed? }
end
