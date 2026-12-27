# pokemon_graphics_compat.rb
#
# Graphics compatibility for Pokemon fan games (postload; certified and
# generic_essentials_* profiles).
#
# REQUIRED SCRIPT: with a certified profile a failure here stops the game
# from starting, so every part below runs in its own guarded section, never
# assumes an engine or game class exists, and the whole file must parse and
# run on Ruby 1.8.7, 1.9.3 and 3.1 (no 1.9 hash syntax, no keyword
# arguments, no Module#prepend, never a public call to Module#include).
#
# What it does:
# 1. Graphics names that mobile builds of fan games expect (poke_width,
#    poke_height, poke_snap_to_bitmap, poke_resize_screen,
#    mkxp_snap_to_bitmap, zeus_play_movie, haveresizescreen). Games that
#    take their "$joiplay" branch call them. They look up their target on
#    every call and are always installed, replacing a game's own
#    definition of the same name.
# 2. Profile-specific restorations. Titan, Uranium and Realidea replace
#    Graphics.snap_to_bitmap with a Windows DLL bridge that answers nil here;
#    for those profiles the snapshot calls go back to the engine copy that
#    pokemon_compat keeps (Graphics.__mkxp_native_snap_to_bitmap). Realidea
#    and Reminiscencia replace Audio through a DLL; for those profiles
#    Audio.__mkxp_restore_native_methods! (also from pokemon_compat) runs
#    once.
# 3. Graphics paths used as bitmaps: "Graphics/..." strings answer width and
#    height, and Sprite#bitmap= / Plane#bitmap= accept a path.
# 4. Two Essentials fixes: a guard in the v18-v19 ball-throw animation when
#    the trainer sprite has no bitmap, and a case-insensitive fallback for
#    GameData::TrainerType.check_file (v18-v21).
# 5. PokemonSystem#screensize for the forks that read it without defining it.
#
# The profile comes from the ".certified-profile" file the host writes into
# MKXP.managed_config_dir; anything missing or unreadable means "no profile".

unless Object.const_defined?(:FGplayPokemonGraphics)
  module FGplayPokemonGraphics
    SNAPSHOT_PROFILES = ['pokemon_titan', 'pokemon_uranium',
                         'pokemon_realidea'].freeze
    AUDIO_PROFILES = ['pokemon_realidea', 'pokemon_reminiscencia'].freeze
    BALL_GUARD_FALLBACK = [-6, 202].freeze
    TRAINER_IMAGE_EXTENSIONS = ['.png', '.gif'].freeze

    # --- small helpers -----------------------------------------------------

    # Runs one independent part of the file. A failure is logged and the
    # remaining parts still install.
    def self.section(label)
      yield
    rescue StandardError, ScriptError => error
      say("#{label} not installed: #{error.class}: #{error.message}")
    end

    def self.say(text)
      return unless Object.const_defined?(:MKXP)
      log = Object.const_get(:MKXP)
      log.puts("[pokemon_graphics_compat] #{text}") if log.respond_to?(:puts)
    rescue StandardError
      nil
    end

    # A top-level constant, without going through const_missing (the engine
    # answers unknown constants with a null stub).
    def self.top_constant(name)
      Object.const_defined?(name) ? Object.const_get(name) : nil
    end

    # Constant defined directly in +owner+ (not inherited, not via Object).
    def self.own_constant(owner, name)
      defined_here = if owner.method(:const_defined?).arity == 1
                       owner.const_defined?(name.to_s)
                     else
                       owner.const_defined?(name, false)
                     end
      defined_here ? owner.const_get(name) : nil
    end

    def self.has_method?(owner, name)
      owner.method_defined?(name) || owner.private_method_defined?(name)
    end

    def self.singleton_of(object)
      class << object; self; end
    end

    # Replaces a singleton method, removing any earlier copy first so a
    # replacement never prints a "method redefined" warning.
    def self.put_singleton(object, name, &body)
      meta = singleton_of(object)
      begin
        meta.send(:remove_method, name)
      rescue NameError
        nil
      end
      meta.send(:define_method, name, &body)
    end

    # Marks a one-time installation; true the first time only.
    def self.first_time?(key)
      @installed ||= {}
      return false if @installed[key]
      @installed[key] = true
    end

    # --- profile -----------------------------------------------------------

    # Read once per load; "" when there is no usable profile file.
    def self.load_profile
      @profile = read_profile
    end

    def self.profile
      @profile.to_s
    end

    def self.read_profile
      mkxp = top_constant(:MKXP)
      return '' unless mkxp && mkxp.respond_to?(:managed_config_dir)
      folder = mkxp.managed_config_dir
      return '' if folder.nil? || folder.to_s.empty?
      path = File.join(folder.to_s, '.certified-profile')
      return '' unless File.file?(path)
      File.read(path).to_s.strip
    rescue StandardError
      ''
    end

    # --- graphics paths ----------------------------------------------------

    GRAPHICS_PREFIX = 'Graphics/'.freeze

    # Width or height of the image at a "Graphics/..." path. The probe
    # bitmap is released straight away.
    def self.measure(path, dimension)
      bitmap_class = top_constant(:Bitmap)
      raise NameError, 'Bitmap is not available' unless bitmap_class
      probe = bitmap_class.new(path)
      begin
        dimension == :width ? probe.width : probe.height
      ensure
        if probe.respond_to?(:dispose) &&
           !(probe.respond_to?(:disposed?) && probe.disposed?)
          probe.dispose
        end
      end
    end

    # String#width / String#height. Other strings keep whatever String did
    # before (normally nothing: NoMethodError, as plain Ruby would say).
    def self.string_dimension(text, dimension, args)
      return measure(text, dimension) if text.start_with?(GRAPHICS_PREFIX)
      earlier = :"__fgplay_string_prior_#{dimension}"
      return text.send(earlier, *args) if has_method?(String, earlier)
      raise NoMethodError.new("undefined method `#{dimension}' for " \
                              "#{text.inspect}:String", dimension)
    end

    # Value handed to Sprite#bitmap= / Plane#bitmap= when it is a String:
    # "" clears the bitmap, anything else is loaded as a Bitmap.
    def self.bitmap_from_path(path)
      return nil if path.empty?
      bitmap_class = top_constant(:Bitmap)
      raise NameError, 'Bitmap is not available' unless bitmap_class
      bitmap_class.new(path)
    end

    # --- ball animation guard -----------------------------------------------

    BALL_MIXIN = :PokeBattle_BallAnimationMixin

    # Wraps ballTracksHand in +mixin+ once. With no trainer sprite, or one
    # without a bitmap, the hand position falls back to BALL_GUARD_FALLBACK.
    def self.guard_ball_mixin(mixin)
      return false unless has_method?(mixin, :ballTracksHand)
      return false if has_method?(mixin, :__fgplay_unguarded_ballTracksHand)
      was_private = mixin.private_method_defined?(:ballTracksHand)
      mixin.send(:alias_method, :__fgplay_unguarded_ballTracksHand,
                 :ballTracksHand)
      mixin.module_eval do
        def ballTracksHand(ball, traSprite, *rest)
          if traSprite.nil? ||
             (traSprite.respond_to?(:bitmap) && traSprite.bitmap.nil?)
            return FGplayPokemonGraphics::BALL_GUARD_FALLBACK.dup
          end
          __fgplay_unguarded_ballTracksHand(ball, traSprite, *rest)
        end
      end
      mixin.send(:private, :ballTracksHand) if was_private
      true
    end

    # Called for every module that is being included anywhere. Only the
    # Essentials ball mixin is acted on; nothing here may disturb include.
    def self.included_somewhere(mod)
      mixin = top_constant(BALL_MIXIN)
      guard_ball_mixin(mod) if mixin && mod.equal?(mixin)
    rescue StandardError => error
      say("ball animation guard failed: #{error.class}: #{error.message}")
    end

    # --- trainer sprites, any letter case ------------------------------------

    def self.three_digits(number)
      number.is_a?(Integer) ? format('%03d', number) : nil
    end

    # First image in the candidate's folder whose name matches the
    # candidate's last path component ignoring case. Answers the candidate's
    # folder prefix plus the on-disk name without extension.
    def self.image_ignoring_case(candidate)
      cut = [candidate.rindex('/'), candidate.rindex('\\')].compact.max
      prefix = cut ? candidate[0..cut] : ''
      wanted = (cut ? candidate[(cut + 1)..-1] : candidate).downcase
      entries = begin
        Dir.entries(prefix.empty? ? '.' : prefix)
      rescue SystemCallError
        return nil
      end
      entries.sort.each do |entry|
        extension = File.extname(entry)
        next unless TRAINER_IMAGE_EXTENSIONS.include?(extension.downcase)
        stem = entry[0, entry.length - extension.length]
        return prefix + stem if stem.downcase == wanted
      end
      nil
    end

    # Fallback for check_file once the game's own lookup found nothing.
    def self.trainer_file_any_case(owner, tr_type, path, optional_suffix,
                                   suffix)
      return nil unless owner.respond_to?(:try_get)
      data = owner.try_get(tr_type)
      return nil if data.nil?
      base = path.to_s
      name = data.id.to_s
      number = data.respond_to?(:id_number) ? three_digits(data.id_number) : nil
      tail = suffix.to_s
      candidates = []
      if optional_suffix && !optional_suffix.to_s.empty?
        extra = optional_suffix.to_s
        candidates << base + name + extra + tail
        candidates << base + number + extra + tail if number
      end
      candidates << base + name + tail
      candidates << base + number + tail if number
      candidates.each do |candidate|
        found = image_ignoring_case(candidate)
        return found if found
      end
      nil
    rescue StandardError => error
      say("trainer sprite lookup failed: #{error.class}: #{error.message}")
      nil
    end
  end
end

# --- 1. Graphics names for mobile builds -----------------------------------
FGplayPokemonGraphics.section('Graphics aliases') do
  graphics = FGplayPokemonGraphics.top_constant(:Graphics)
  if graphics.is_a?(Module)
    FGplayPokemonGraphics.put_singleton(graphics, :haveresizescreen) do |*ignored|
      true
    end
    FGplayPokemonGraphics.put_singleton(graphics, :poke_width) do |*ignored|
      width
    end
    FGplayPokemonGraphics.put_singleton(graphics, :poke_height) do |*ignored|
      height
    end
    FGplayPokemonGraphics.put_singleton(graphics, :poke_snap_to_bitmap) do |*ignored|
      snap_to_bitmap
    end
    FGplayPokemonGraphics.put_singleton(graphics, :mkxp_snap_to_bitmap) do |*ignored|
      snap_to_bitmap
    end
    FGplayPokemonGraphics.put_singleton(graphics, :poke_resize_screen) do |w, h, *ignored|
      resize_screen(w, h)
    end
    # The Zeus video plugin passes extra options; the engine takes the name.
    FGplayPokemonGraphics.put_singleton(graphics, :zeus_play_movie) do |filename, *ignored|
      play_movie(filename)
    end
  end
end

FGplayPokemonGraphics.load_profile

# --- 2a. Engine screenshots for games that replace snap_to_bitmap -----------
FGplayPokemonGraphics.section('native snapshot') do
  graphics = FGplayPokemonGraphics.top_constant(:Graphics)
  if FGplayPokemonGraphics::SNAPSHOT_PROFILES.include?(FGplayPokemonGraphics.profile) &&
     graphics.is_a?(Module) &&
     graphics.respond_to?(:__mkxp_native_snap_to_bitmap)
    [:snap_to_bitmap, :poke_snap_to_bitmap, :mkxp_snap_to_bitmap].each do |name|
      FGplayPokemonGraphics.put_singleton(graphics, name) do |*args|
        __mkxp_native_snap_to_bitmap(*args)
      end
    end
    FGplayPokemonGraphics.say("#{FGplayPokemonGraphics.profile}: snapshots use the engine framebuffer")
  end
end

# --- 2b. Engine audio for games that replace Audio --------------------------
FGplayPokemonGraphics.section('native audio') do
  audio = FGplayPokemonGraphics.top_constant(:Audio)
  if FGplayPokemonGraphics::AUDIO_PROFILES.include?(FGplayPokemonGraphics.profile) &&
     audio && audio.respond_to?(:__mkxp_restore_native_methods!) &&
     FGplayPokemonGraphics.first_time?(:native_audio)
    audio.__mkxp_restore_native_methods!
    FGplayPokemonGraphics.say("#{FGplayPokemonGraphics.profile}: Audio uses the engine methods")
  end
end

# --- 3a. "Graphics/..." strings know their image size -----------------------
FGplayPokemonGraphics.section('String#width/height') do
  if FGplayPokemonGraphics.first_time?(:string_dimensions)
    [:width, :height].each do |dimension|
      if FGplayPokemonGraphics.has_method?(String, dimension)
        String.send(:alias_method, :"__fgplay_string_prior_#{dimension}", dimension)
      end
    end
    String.send(:define_method, :width) do |*args|
      FGplayPokemonGraphics.string_dimension(self, :width, args)
    end
    String.send(:define_method, :height) do |*args|
      FGplayPokemonGraphics.string_dimension(self, :height, args)
    end
  end
end

# --- 3b. Sprite#bitmap= / Plane#bitmap= accept a path -----------------------
# Runs thousands of times per scene: only a type check unless the value is
# a String. A Plane that inherits from Sprite is already covered.
[:Sprite, :Plane].each do |class_name|
  FGplayPokemonGraphics.section("#{class_name}#bitmap=") do
    klass = FGplayPokemonGraphics.top_constant(class_name)
    if klass.is_a?(Class) && klass.method_defined?(:bitmap=) &&
       !FGplayPokemonGraphics.has_method?(klass, :__fgplay_plain_bitmap_assign)
      klass.send(:alias_method, :__fgplay_plain_bitmap_assign, :bitmap=)
      klass.class_eval do
        def bitmap=(value)
          if value.is_a?(String)
            value = FGplayPokemonGraphics.bitmap_from_path(value)
          end
          __fgplay_plain_bitmap_assign(value)
        end
      end
    end
  end
end

# --- 4a. Ball-throw animation guard (Essentials v18-v19) ---------------------
# Guard the mixin now if it is complete, and watch inclusions for the case
# where it is defined or finished later (folder-based script loaders).
FGplayPokemonGraphics.section('ball animation guard') do
  mixin = FGplayPokemonGraphics.top_constant(FGplayPokemonGraphics::BALL_MIXIN)
  FGplayPokemonGraphics.guard_ball_mixin(mixin) if mixin.is_a?(Module)
  unless FGplayPokemonGraphics.has_method?(Module, :__fgplay_plain_append_features)
    class Module
      alias_method :__fgplay_plain_append_features, :append_features
      private :__fgplay_plain_append_features

      # Module#include calls this once per included module; the result and
      # the arguments of include itself are untouched.
      def append_features(target)
        FGplayPokemonGraphics.included_somewhere(self)
        __fgplay_plain_append_features(target)
      end
      private :append_features
    end
  end
end

# --- 4b. Trainer sprites in any letter case (Essentials v18-v21) -------------
# Only when GameData::TrainerType already exists: with folder-based loaders
# this file runs before the game defines it and nothing is installed.
FGplayPokemonGraphics.section('trainer sprite lookup') do
  game_data = FGplayPokemonGraphics.top_constant(:GameData)
  trainer_type = nil
  if game_data.is_a?(Module)
    trainer_type = FGplayPokemonGraphics.own_constant(game_data, :TrainerType)
  end
  if trainer_type.is_a?(Module) && trainer_type.respond_to?(:check_file)
    meta = FGplayPokemonGraphics.singleton_of(trainer_type)
    unless FGplayPokemonGraphics.has_method?(meta, :__fgplay_exact_check_file)
      meta.send(:alias_method, :__fgplay_exact_check_file, :check_file)
      meta.send(:define_method, :check_file) do |tr_type, path, *rest|
        found = __fgplay_exact_check_file(tr_type, path, *rest)
        if found
          found
        else
          # Defaults as in Essentials: optional_suffix = "", suffix = "".
          optional_suffix = rest.empty? ? '' : rest[0]
          suffix = rest.length > 1 ? rest[1] : ''
          FGplayPokemonGraphics.trainer_file_any_case(self, tr_type, path,
                                                      optional_suffix, suffix)
        end
      end
    end
  end
end

# --- 5. PokemonSystem#screensize ---------------------------------------------
# Added to the class once the game has defined it: creating the class earlier
# would take away the superclass some forks give it. What the game defines wins.
FGplayPokemonGraphics.section('PokemonSystem#screensize') do
  options = FGplayPokemonGraphics.top_constant(:PokemonSystem)
  if options.is_a?(Class)
    options.class_eval do
      unless FGplayPokemonGraphics.has_method?(self, :screensize)
        def screensize; @screensize ||= 1.0; end
      end
      unless FGplayPokemonGraphics.has_method?(self, :screensize=)
        def screensize=(value); @screensize = value; end
      end
    end
  end
end
