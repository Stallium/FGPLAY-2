# fgplay_asset_tolerance.rb
# Keeps a game running when one of its own files is missing.
#
# Fangame downloads often lack a sound effect or a picture the scripts still
# reference (renamed files, partial patches, mis-cased names). On desktop
# RPG Maker a missing audio file is silent; mkxp raises Errno::ENOENT and the
# whole game stops. Audio is never control flow, so a missing BGM/BGS/ME/SE is
# always skipped. Missing pictures become a blank bitmap only when the host
# enables `tolerantAssets=1` in .fgplay-launch-flags (offered after a failed
# launch): some scripts probe for optional files with begin/rescue, and those
# must keep seeing the original error by default.
#
# Ruby 1.8.7 compatible.

module FGplayAssetTolerance
  @reported = {}

  def self.flag(name)
    defined?(FGPLAY_LAUNCH_FLAGS) && FGPLAY_LAUNCH_FLAGS[name] == '1'
  end

  def self.missing_file_error?(error)
    return true if defined?(Errno::ENOENT) && error.is_a?(Errno::ENOENT)
    message = error.message.to_s.downcase
    message.include?('unable to find') || message.include?('no such file') ||
      message.include?('not found')
  end

  def self.report(kind, name)
    key = kind.to_s + ':' + name.to_s
    return if @reported[key]
    @reported[key] = true
    begin
      $stderr.puts('FGPLAY_MISSING_ASSET ' + kind.to_s + ' ' + name.to_s)
    rescue StandardError
    end
  end
end

if defined?(Audio)
  module Audio
    class << self
      [:bgm_play, :bgs_play, :me_play, :se_play].each do |name|
        next unless method_defined?(name)
        original = ('fgplay_untolerant_' + name.to_s).to_sym
        next if method_defined?(original)
        alias_method original, name
        define_method(name) do |*args|
          begin
            send(original, *args)
          rescue StandardError => error
            raise unless FGplayAssetTolerance.missing_file_error?(error)
            FGplayAssetTolerance.report('audio', args.first)
            nil
          end
        end
      end
    end
  end
end

if FGplayAssetTolerance.flag('tolerantAssets') && defined?(Bitmap) &&
   !Bitmap.method_defined?(:fgplay_untolerant_initialize)
  class Bitmap
    alias_method :fgplay_untolerant_initialize, :initialize

    def initialize(*args)
      fgplay_untolerant_initialize(*args)
    rescue StandardError => error
      raise unless args.length == 1 && args.first.is_a?(String) &&
                   FGplayAssetTolerance.missing_file_error?(error)
      FGplayAssetTolerance.report('bitmap', args.first)
      fgplay_untolerant_initialize(32, 32)
    end
  end
end
