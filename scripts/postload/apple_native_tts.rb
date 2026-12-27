# Native Apple text-to-speech adapter. Rejuvenation's original macOS branch
# launches `/usr/bin/say`; the runner must not create a child process, so its
# public TTS contract is redirected to NSSpeechSynthesizer instead.
if defined?(System) && System.respond_to?(:speak)
  class AppleNativeTextToSpeech
    def self.isSupported?
      true
    end

    def speak(message, interrupt = false)
      System.speak(message.to_s, !!interrupt)
    end

    def clear
      System.stop_speaking
    end
  end

  if defined?($tts)
    begin
      $tts.clear if $tts && $tts.respond_to?(:clear)
    rescue StandardError
    end
    $tts = AppleNativeTextToSpeech.new
  end
end
