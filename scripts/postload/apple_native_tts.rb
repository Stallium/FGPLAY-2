# Native Apple text-to-speech adapter. It avoids Windows DLLs and subprocesses
# and uses AVSpeechSynthesizer through the in-process System bridge.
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
