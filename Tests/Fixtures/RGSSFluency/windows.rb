# encoding: UTF-8
# Synthetic window, real RGSS graphics/Input and real Win32API capabilities.
# The archive loads this definition before Main and production postloads.
module RPGMRFluency
  def self.now
    raise 'Native monotonic System.uptime unavailable' unless defined?(System) && System.respond_to?(:uptime)
    System.uptime.to_f
  end
end
class RPGMRFixtureCursor
  attr_accessor :cursor
  def initialize; @cursor = 0; end
end
class Window_TextEntry_Keyboard
  attr_accessor :active
  attr_reader :original_updates, :reads, :insertions, :deletions
  def initialize
    @active = true; @helper = RPGMRFixtureCursor.new; @chars = []; @limit = 12
    @frame = 0; @original_updates = 0; @reads = 0; @insertions = 0; @deletions = 0
    @bitmap = Bitmap.new(576, 126); @bitmap.font.size = 22
    @sprite = Sprite.new; @sprite.bitmap = @bitmap; @sprite.x = 32; @sprite.y = 280
    Input.text_input = true if RPGMRFluency::MODE == :modern
    refresh
  end
  def text; @chars.join; end
  def insert(char)
    return if @chars.length >= @limit
    @chars.insert(@helper.cursor, char); @helper.cursor += 1; @insertions += 1; refresh
    report_text
  end
  def delete
    return if @helper.cursor <= 0
    @helper.cursor -= 1; @chars.delete_at(@helper.cursor); @deletions += 1; refresh; report_text
  end
  def deleteAtCursor
    return if @helper.cursor >= @chars.length
    @chars.delete_at(@helper.cursor); @deletions += 1; refresh; report_text
  end
  def report_text
    # Only this generated fixture logs its synthetic input, never real games.
    puts "RPGMR_FLUENCY_TEXT mode=#{RPGMRFluency::MODE} bytes=#{text.unpack('H*')[0]} chars=#{@chars.length} cursor=#{@helper.cursor} insertions=#{@insertions} deletions=#{@deletions} monotonic=#{RPGMRFluency.now}"
  end
  def refresh
    @bitmap.fill_rect(0,0,576,126,Color.new(25,38,62))
    @bitmap.draw_text(12,4,552,28,"Keyboard #{RPGMRFluency::MODE}: enter ñá, then backspace")
    @bitmap.draw_text(12,36,552,32,text)
    @bitmap.draw_text(12,76,552,28,"chars=#{@chars.length}/#{@limit} cursor=#{@helper.cursor}")
  end
  def update
    @original_updates += 1
    return unless active
    if RPGMRFluency::MODE == :legacy
      unless @getKeyboardState
        @getKeyboardState = Win32API.new('user32','GetKeyboardState','p','i')
        @toUnicode = Win32API.new('user32','ToUnicode','iippii','i')
        puts "RPGMR_FLUENCY_LEGACY_HANDLES real=1 monotonic=#{RPGMRFluency.now}"
        return
      end
      raise 'Production capability adapter failed: legacy desktop update ran twice'
    end
    # Modern path owns the native text stream. Adapter must not add a consumer.
    @reads += 1; Input.gets.to_s.scan(/./m).each do |char|
      insert(char) unless ["\r","\n","\b","\e"].include?(char)
    end
    if Input.triggerex?(0x08) || Input.repeatex?(0x08)
      delete
    elsif Input.triggerex?(0x2E) || Input.repeatex?(0x2E)
      deleteAtCursor
    end
  end
  def dispose
    @active = false; Input.text_input = false if RPGMRFluency::MODE == :modern
    @sprite.dispose; @bitmap.dispose
  end
end
