# encoding: UTF-8
$stdout.sync = true
raise 'Fixture requires production capability adapter' if RPGMRFluency::MODE != :none && !defined?(RunnerRuby18TextInputCompat)
Graphics.frame_rate = RPGMRFluency::FPS
background = Bitmap.new(640,480); background.font.size=22
background.fill_rect(0,0,640,480,Color.new(18,24,42))
background.draw_text(32,24,576,32,'RPGMR Fluency synthetic fixture')
background.draw_text(32,64,576,32,"mode=#{RPGMRFluency::MODE} initialFPS=#{RPGMRFluency::FPS}")
background.draw_text(32,106,576,32,'Marker advances 2 pixels per logical update')
sprite=Sprite.new; sprite.bitmap=background
marker=Sprite.new;marker.bitmap=Bitmap.new(32,32)
marker.bitmap.fill_rect(0,0,32,32,Color.new(91,214,154));marker.y=210
window=RPGMRFluency::MODE == :none ? nil : Window_TextEntry_Keyboard.new
started=RPGMRFluency.now;deadline=started+90;next_report=started+1
next_resource=started+5;next_gc=started+8;ticks=0;position=0;last_rate=Graphics.frame_rate
puts "RPGMR_FLUENCY_BOOT mode=#{RPGMRFluency::MODE} target=#{last_rate} monotonic=#{started} actual_input=1 synthetic_project=1"
begin
  loop do
    now=RPGMRFluency.now
    break if now>=deadline
    if RPGMRFluency::MODE == :none
      rate=[40,50,60][((now-started)/15).to_i % 3]
      if rate!=last_rate
        Graphics.frame_rate=rate;last_rate=rate
        puts "RPGMR_FLUENCY_RATE target=#{rate} tick=#{ticks} monotonic=#{now}"
      end
    end
    # Reassertion is deliberate: production must preserve absolute deadlines.
    Graphics.frame_rate=last_rate
    Input.update;window.update if window
    position+=2;marker.x=32+(position%544)
    Graphics.update;ticks+=1;now=RPGMRFluency.now
    if now>=next_resource
      t=RPGMRFluency.now;loaded=Bitmap.new('Graphics/Pictures/fixture');loaded.dispose
      puts "RPGMR_FLUENCY_LOAD ms=#{(RPGMRFluency.now-t)*1000} tick=#{ticks} monotonic=#{now}"
      next_resource=now+5
    end
    if now>=next_gc
      t=RPGMRFluency.now;GC.start
      puts "RPGMR_FLUENCY_GC ms=#{(RPGMRFluency.now-t)*1000} tick=#{ticks} monotonic=#{now}"
      next_gc=now+8
    end
    if now>=next_report
      puts "RPGMR_FLUENCY_SAMPLE target=#{last_rate} tick=#{ticks} pixels=#{position} marker_x=#{marker.x} monotonic=#{now} elapsed=#{now-started} original_updates=#{window ? window.original_updates : 0} modern_reads=#{window ? window.reads : 0} text_active=#{Input.text_input}"
      next_report=now+1
    end
  end
ensure
  window.dispose if window
  marker.bitmap.dispose;marker.dispose;background.dispose;sprite.dispose
  puts "RPGMR_FLUENCY_COMPLETE tick=#{ticks} monotonic=#{RPGMRFluency.now}"
end
