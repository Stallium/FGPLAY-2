# encoding: UTF-8
# portable_script_loader.rb
#
# Pokémon Reborn and Rejuvenation load loose Ruby files through
# Scripts/ScriptLoader.rb, which has two paths: one for the game's own Windows
# build of mkxp-z (its native tilemap, extra Input buttons, a Net::HTTP
# updater) and one for players that are not that build, chosen with $joiplay.
# This engine is not their build, so a game with that loader runs with
# $joiplay, as every game does on iPhone, and the loader's two checks for that
# other player are adapted when the game reads it:
# - the package gate (Game.exe must be empty) admits the Windows package once
#   every listed script file is there;
# - gem(name) uses the game's gems/name.rb when it exists, otherwise the real
#   require.
# The loader also asks for MKXP.plugin_version and MKXP.apply_overrides.
# Other games keep $joiplay unset. Parses on Ruby 1.8.7, 1.9.3 and 3.1; acts
# only on Ruby 3, the engine these loaders are written for.

module RPGMRPortableScriptLoader
  LOADER = 'Scripts/ScriptLoader.rb'
  MAX_SOURCE_BYTES = 65536
  PACKAGE_GATE = /!File\.exist\?\(["']Game\.exe["']\)\s*\|\|\s*File\.size\(["']Game\.exe["']\)\s*>\s*0/
  PACKAGE_MESSAGE = 'Please download the JoiPlay version of the game instead of the Windows version.'
  GEM_REDIRECT = "def gem(name)\n  if $joiplay\n    require File.expand_path(\"../gems/\" + name + \".rb\", __FILE__)\n  else\n    require name\n  end\nend"
  # How the loader ends after an error: waiting for F12, which restarts the
  # game. The game says so nowhere, so OK does it too.
  ENDING = /^([ \t]*)loop do\n\1  Graphics\.update\n\1  Input\.update\n\1end$/

  # What is recognized is what is adapted: the question about Game.exe, the
  # script list it is replaced with, and gem(name). A game that updates itself
  # rewrites the rest of its loader, and must keep the same path.
  def self.contract?(source)
    source.is_a?(String) && source.size <= MAX_SOURCE_BYTES &&
      source.scan(PACKAGE_GATE).size == 1 &&
      source.include?('if $joiplay') && source.include?(PACKAGE_MESSAGE) &&
      source.include?('SCRIPTS.each do |path|') && source.include?(GEM_REDIRECT)
  end

  def self.loader?(path)
    path.is_a?(String) && File.expand_path(path) == File.expand_path(LOADER)
  end

  # Line numbers, the failure branch and every later check stay as they are.
  def self.adapt(source)
    adapted = source.sub(PACKAGE_GATE, '!RPGMRPortableScriptLoader.admit!(SCRIPTS)')
    adapted = adapted.sub(GEM_REDIRECT, GEM_REDIRECT.sub('if $joiplay',
      'if $joiplay && File.file?(File.expand_path("../gems/" + name + ".rb", __FILE__))'))
    adapted.sub(ENDING) { |ending| ending.sub('Input.update', 'Input.update; raise Reset if Input.trigger?(Input::C)') }
  end

  def self.admit!(scripts)
    raise 'La lista de scripts del juego no es válida.' unless scripts.is_a?(Array) && scripts.size > 0 && scripts.size <= 1024
    root = File.realpath('Scripts') + File::SEPARATOR
    selected = scripts.compact
    raise 'El juego no contiene módulos Ruby seleccionados.' if selected.empty?
    missing = []
    selected.each do |entry|
      unless entry.is_a?(String) && entry.size <= 512 && entry !~ /\A[\\\/]|\x00/ &&
          entry.split(/[\\\/]/).all? { |part| part != '..' && part != '.' && !part.empty? }
        raise 'El cargador contiene una ruta de script no válida.'
      end
      path = 'Scripts/' + entry + '.rb'
      begin
        canonical = File.realpath(path)
        valid = canonical.index(root) == 0 && File.file?(path) && File.readable?(path) && File.size(path) > 0
      rescue SystemCallError
        valid = false
      end
      missing << entry unless valid
    end
    unless missing.empty?
      raise 'El paquete del juego está incompleto: faltan módulos Ruby (' + missing.first(8).join(', ') + ').'
    end
    true
  end
end

if RUBY_VERSION.to_i >= 3
  rpgmr_portable_loader_source = begin
    File.file?(RPGMRPortableScriptLoader::LOADER) ? File.read(RPGMRPortableScriptLoader::LOADER) : nil
  rescue StandardError
    nil
  end
  if RPGMRPortableScriptLoader.contract?(rpgmr_portable_loader_source)
    $joiplay = true

    module MKXP
      class << self
        def plugin_version
          99_999
        end unless method_defined?(:plugin_version)

        # FGplay rewrites no script text: the section comes back as it is.
        def apply_overrides(code)
          code.is_a?(String) ? code.dup : code
        end unless method_defined?(:apply_overrides)
      end
    end

    # With $joiplay these games keep their saves in "Save Data/" inside the
    # game folder. Keep them where the same game saves on its own Mac build,
    # the engine's data directory, which is FGplay's save folder.
    module RPGMRPortableSaveFolder
      def getSaveFolder
        folder = super
        if folder.is_a?(String) && folder.sub(/\A\.\//, '').chomp('/') == 'Save Data'
          System.data_directory
        else
          folder
        end
      end
    end
    module RTP
    end
    RTP.singleton_class.send(:prepend, RPGMRPortableSaveFolder)

    class << File
      unless method_defined?(:rpgmr_read_without_portable_loader)
        alias_method :rpgmr_read_without_portable_loader, :read
        def read(*args)
          source = rpgmr_read_without_portable_loader(*args)
          if args.size == 1 && RPGMRPortableScriptLoader.loader?(args[0]) &&
              RPGMRPortableScriptLoader.contract?(source)
            RPGMRPortableScriptLoader.adapt(source)
          else
            source
          end
        end
        ruby2_keywords :read if respond_to?(:ruby2_keywords, true)
      end
    end
  end
end
