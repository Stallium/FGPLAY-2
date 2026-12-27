# pokemon_online_stubs.rb
#
# Offline answers for the online features of some Pokemon Essentials fan
# games (postload; certified and generic_essentials_* profiles).
#
# Some Essentials v13-v19 forks ship modules that need Windows DLLs or the
# internet: GameJolt trophies and scores, a runtime asset downloader, a font
# installer that writes to the Windows registry, and the error texts of the
# "Berka" network library. The engine's unknown-constant hook cannot help
# because the games define these modules themselves, so their methods are
# replaced here, after the game's scripts, by harmless versions that always
# take the "offline" path.
#
# - Nothing happens unless the game has a PokemonSystem class or
#   pokemon_compat marked an Essentials profile (FGPLAY_ESSENTIALS_PROFILE).
# - Each module below is installed on its own: a conflict in one (say the
#   game made GameJolt a class) is logged and the rest still install.
# - Methods and constants of the game's modules that are not listed here are
#   kept. Listed ones are replaced; a constant is only reassigned when its
#   value differs, so a second load prints no warnings.
# - With folder-based script loaders this runs before the game, and the
#   game's later definitions win.
#
# Must parse and run on Ruby 1.8.7, 1.9.3 and 3.1. No connections, files,
# threads, and no globals touched other than $inputText (enter_text) and
# $user / $password (logoff).

if Object.const_defined?(:FGPLAY_ESSENTIALS_PROFILE) ||
   (Object.const_defined?(:PokemonSystem) &&
    Object.const_get(:PokemonSystem).is_a?(Class))

  unless Object.const_defined?(:FGplayOnlineStubs)
    module FGplayOnlineStubs
      # Runs one block of stubs; a failure is logged and does not stop the
      # others.
      def self.block(label)
        # Labels are module names or (lower-case) function names.
        existed = label.to_s =~ /\A[A-Z]/ && Object.const_defined?(label)
        yield
        @installed ||= []
        @installed << (existed ? "#{label} (existing module reopened)" : label.to_s)
      rescue StandardError, ScriptError => error
        reason = error.message.to_s.split("\n").first
        say("#{label} left as the game defined it (#{error.class}: #{reason})")
      end

      def self.say(text)
        return unless Object.const_defined?(:MKXP)
        log = Object.const_get(:MKXP)
        log.puts("[pokemon_online_stubs] #{text}") if log.respond_to?(:puts)
      rescue StandardError
        nil
      end

      def self.report
        names = @installed || []
        say("offline stubs installed: #{names.join(', ')}") unless names.empty?
        @installed = []
      end

      # Drops +object+'s own singleton methods with these names, so the
      # definitions that follow replace them without "method redefined"
      # warnings.
      def self.clear_singleton(object, *names)
        meta = class << object; self; end
        names.each do |name|
          begin
            meta.send(:remove_method, name)
          rescue NameError
            nil
          end
        end
      end

      # Constant defined directly in +owner+ (1.8 only has the one-argument
      # form, which already ignores ancestors).
      def self.own_constant?(owner, name)
        if owner.method(:const_defined?).arity == 1
          owner.const_defined?(name.to_s)
        else
          owner.const_defined?(name, false)
        end
      end

      # Sets owner::name to +value+ unless it already holds an equal value
      # (equally frozen). Removing first avoids "already initialized
      # constant" warnings.
      def self.settle_constant(owner, name, value)
        if own_constant?(owner, name)
          current = owner.const_get(name)
          return if current == value && current.frozen? == value.frozen?
          owner.send(:remove_const, name)
        end
        owner.const_set(name, value)
      end
    end
  end

  # --- Downloader: nothing to download, already finished --------------------
  FGplayOnlineStubs.block(:Downloader) do
    module Downloader
      FGplayOnlineStubs.clear_singleton(self, :createIfNecessary, :download,
                                        :downloading?, :finishUp, :progress?,
                                        :startNext, :update)
      def self.createIfNecessary(file); nil; end
      def self.download(url, filename); nil; end
      def self.downloading?; false; end
      def self.finishUp; nil; end
      def self.progress?; 100; end
      def self.startNext; nil; end
      def self.update; nil; end
    end
  end

  # --- Berka network library: its error texts --------------------------------
  FGplayOnlineStubs.block(:Berka) do
    module Berka
      module NetErrorErr
        [['ConFtp',   'Could not connect to the FTP server.'],
         ['ConHttp',  'Could not connect to the server.'],
         ['ConIn',    'Could not connect to the Internet.'],
         ['DownFtp',  'The FTP download failed.'],
         ['Mkdir',    'Could not create the folder.'],
         ['NoFFtpEx', 'The file to upload does not exist.'],
         ['NoFFtpIn', 'The file to download does not exist.'],
         ['NoFile',   'There is no file to download.'],
         ['TranHttp', 'The HTTP download failed.'],
         ['UpFtp',    'The FTP upload failed.']].each do |name, text|
          FGplayOnlineStubs.settle_constant(self, name, text.freeze)
        end
      end
    end
  end

  # --- pbGetTextFromInternet: no text from outside ---------------------------
  FGplayOnlineStubs.block(:pbGetTextFromInternet) do
    begin
      Object.send(:remove_method, :pbGetTextFromInternet)
    rescue NameError
      nil
    end
    Object.send(:define_method, :pbGetTextFromInternet) { |url| '' }
    Object.send(:private, :pbGetTextFromInternet)
  end

  # --- FontInstaller: fonts ship with the engine -----------------------------
  # Only install is replaced; the game's font lists and helpers stay.
  FGplayOnlineStubs.block(:FontInstaller) do
    module FontInstaller
      FGplayOnlineStubs.clear_singleton(self, :install)
      def self.install(*ignored); nil; end
    end
  end

  # --- autosave: for Essentials 19+ autosave plugins -------------------------
  # Kernel's copy is only a fallback: a top-level autosave defined by the
  # game (a private Object method) is found first.
  FGplayOnlineStubs.block(:autosave) do
    unless Kernel.method_defined?(:autosave) ||
           Kernel.private_method_defined?(:autosave)
      module Kernel
        def autosave(*ignored); nil; end
        module_function :autosave
      end
    end
  end

  # --- GameJolt: never logged in, no trophies, no scores ---------------------
  # The answers are kept exactly as games have seen them so far, including
  # login answering true while is_logged_in answers false.
  FGplayOnlineStubs.block(:GameJolt) do
    module GameJolt
      @login_status = -1
      @last_error = ''

      FGplayOnlineStubs.clear_singleton(
        self, :authenticate, :award_trophy, :call, :do_request, :enter_text,
        :get_error, :get_highscores, :get_highscores_formatted,
        :get_userdata_string, :has_already_got_trophy?, :has_login_data,
        :is_logged_in, :login, :login_status, :logoff, :make_bool,
        :reset_status, :show_highscores, :submit_score, :sync_trophies)

      def self.authenticate(user, token); true; end
      def self.award_trophy(trophy_id); nil; end
      def self.call; login; end
      def self.do_request(base_url); { 'success' => 'false' }; end

      # Text entry through Essentials when it is there at call time; the
      # result is also left in $inputText, where GameJolt scripts read it.
      def self.enter_text(text = '', var = nil, max_char = 30)
        return nil unless respond_to?(:pbEnterText, true)
        $inputText = pbEnterText(text, 0, max_char, '', 3, nil)
      end

      def self.get_error; @last_error; end
      def self.get_highscores(*ignored); nil; end
      def self.get_highscores_formatted(*ignored); ''; end
      def self.get_userdata_string; nil; end
      def self.has_already_got_trophy?(trophy_id); false; end
      def self.has_login_data; 'FGplay'; end
      def self.is_logged_in; false; end
      def self.login; true; end
      def self.login_status; @login_status; end

      def self.logoff
        @login_status = -1
        $user = nil
        $password = nil
        nil
      end

      def self.make_bool(value)
        value.is_a?(String) && value == 'true'
      end

      def self.reset_status
        @login_status = -1
      end

      def self.show_highscores(*ignored); nil; end
      def self.submit_score(score, *ignored); false; end
      def self.sync_trophies; nil; end
    end
  end

  # --- ADIK::DATA: settings read by GameJolt-aware save code -----------------
  FGplayOnlineStubs.block(:ADIK) do
    module ADIK
      module DATA
        FGplayOnlineStubs.settle_constant(self, 'AUTOSAVE', false)
        FGplayOnlineStubs.settle_constant(self, 'DATA_PATH', 'CURRENT'.freeze)
        FGplayOnlineStubs.settle_constant(self, 'FILENAME', 'gjdata.data'.freeze)
        FGplayOnlineStubs.settle_constant(self, 'FOLDER', [].freeze)
      end
    end
  end

  # --- PokeUpdater: never hand over to a desktop updater ----------------------
  # Game-online sessions only (offline, the updater never finds the network).
  # The game still reports a new version and offers its download link; it
  # does not try IO.popen(updater), which iOS cannot run, and a forced update
  # the player accepts leaves the game running instead of failing.
  if Object.const_defined?(:FGplayNetworkShim) &&
     FGplayNetworkShim.respond_to?(:online?) && FGplayNetworkShim.online?
    FGplayOnlineStubs.block(:PokeUpdater) do
      if Object.const_defined?(:PokeUpdater) &&
         Object.const_get(:PokeUpdater).respond_to?(:validate_version, true)
        updater = Object.const_get(:PokeUpdater)
        meta = class << updater; self; end
        unless meta.method_defined?(:__fgplay_validate_version) ||
               meta.private_method_defined?(:__fgplay_validate_version)
          meta.send(:alias_method, :__fgplay_validate_version, :validate_version)
          meta.send(:define_method, :validate_version) do |*args|
            url = args[0]
            from_update_button = args.size > 1 ? args[1] : false
            begin
              __fgplay_validate_version(url, from_update_button, false)
            rescue IOError
              nil
            end
          end
        end
      end
    end
  end

  FGplayOnlineStubs.report
end
