# encoding: UTF-8
# Adapt the packaging check used by portable, loose-script RGSS loaders.
# A Windows executable is irrelevant to our embedded Ruby runtime. It is NOT
# evidence that the selected Ruby modules or native APIs are available, either.
# Inspect that actual contract before replacing this one packaging predicate.
# No game files, File.size results, load order or error handlers are changed.
# Keep Ruby 1.8-compatible syntax: this preload is shared by all three VMs.
module RPGMRPortableScriptLoader
  MAX_SOURCE_BYTES = 65536
  PACKAGE_GATE = /!File\.exist\?\(["']Game\.exe["']\)\s*\|\|\s*File\.size\(["']Game\.exe["']\)\s*>\s*0/
  PACKAGE_MESSAGE = 'Please download the JoiPlay version of the game instead of the Windows version.'
  GEM_REDIRECT = "def gem(name)\n  if $joiplay\n    require File.expand_path(\"../gems/\" + name + \".rb\", __FILE__)\n  else\n    require name\n  end\nend"
  # How the loader ends after an error: waiting for F12, which restarts the
  # game. There is no such key on a phone, so OK does it.
  ENDING = /^([ \t]*)loop do\n\1  Graphics\.update\n\1  Input\.update\n\1end$/
  module_function

  def native_platform?
    defined?(System) && System.respond_to?(:platform) && System.platform == 'iOS'
  end

  def loader?(path)
    path.is_a?(String) && path =~ /(?:\A|[\\\/])ScriptLoader\.rb\z/ &&
      File.expand_path(path) == File.expand_path('Scripts/ScriptLoader.rb')
  end

  def adapt(path, source)
    return source unless loader?(path) && source.is_a?(String)
    return source unless native_platform?
    return source if source.size > MAX_SOURCE_BYTES
    # What is recognized is what is adapted: the question about Game.exe and
    # the script list it is replaced with. A game that updates itself rewrites
    # the rest of its loader, and would no longer start if that mattered.
    return source unless source.scan(PACKAGE_GATE).size == 1
    return source unless source.include?('if $joiplay') && source.include?(PACKAGE_MESSAGE) &&
      source.include?('SCRIPTS.each do |path|')
    # Retain line numbering, the failure branch and all downstream checks.
    adapted = source.sub(PACKAGE_GATE, '!RPGMRPortableScriptLoader.admit!(SCRIPTS)')
    # The mobile distribution bundles some standard libraries in gems/; the
    # Windows distribution keeps them in stdlib/. Prefer a bundled module when
    # it exists, otherwise use Ruby's real require/load path. Missing libraries
    # still raise LoadError; no fake module or success result is manufactured.
    adapted = adapted.sub(GEM_REDIRECT, GEM_REDIRECT.sub('if $joiplay',
      'if $joiplay && File.file?(File.expand_path("../gems/" + name + ".rb", __FILE__))'))
    adapted.sub(ENDING) { |ending| ending.sub('Input.update', 'Input.update; raise Reset if Input.trigger?(Input::C)') }
  end

  # A loader opened for reading gives the same text as File.read.
  def follow(file, path)
    class << file
      attr_accessor :rpgmr_loader_path
      def read(*args)
        source = super
        args.empty? ? RPGMRPortableScriptLoader.adapt(rpgmr_loader_path, source) : source
      end
    end
    file.rpgmr_loader_path = path
    file
  end

  def admit!(scripts)
    raise 'El cargador portable requiere el motor Ruby 3.1.' unless RUBY_VERSION.split('.')[0, 2].map { |v| v.to_i } == [3, 1]
    raise 'El motor no puede aplicar el contrato del cargador portable.' unless native_platform? &&
      defined?(MKXP) && MKXP.respond_to?(:apply_overrides) &&
      defined?(Graphics) && Graphics.respond_to?(:update) &&
      defined?(Input) && Input.respond_to?(:update) &&
      defined?(Audio) && Audio.respond_to?(:se_play)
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
    System.puts('[COMPAT] portable_script_loader v1: validated ' + selected.size.to_s +
      ' Ruby modules; native runtime does not execute Game.exe') if System.respond_to?(:puts)
    true
  end
end

# Only full text reads of this loader are candidates, through File.read or
# File.open. Partial/binary reads, all assets and all other source files retain
# the original IO behavior. Alias the existing case-folding methods, rather
# than replacing path resolution or eval.
class << File
  unless method_defined?(:rpgmr_read_without_portable_loader)
    alias_method :rpgmr_read_without_portable_loader, :read
    def read(*args)
      source = rpgmr_read_without_portable_loader(*args)
      args.size == 1 ? RPGMRPortableScriptLoader.adapt(args[0], source) : source
    end
    ruby2_keywords :read if respond_to?(:ruby2_keywords, true)

    alias_method :rpgmr_open_without_portable_loader, :open
    def open(*args, &block)
      unless (args.size == 1 || args[1] == 'r') && RPGMRPortableScriptLoader.loader?(args[0])
        return rpgmr_open_without_portable_loader(*args, &block)
      end
      return RPGMRPortableScriptLoader.follow(rpgmr_open_without_portable_loader(*args), args[0]) unless block
      rpgmr_open_without_portable_loader(*args) { |file| block.call(RPGMRPortableScriptLoader.follow(file, args[0])) }
    end
    ruby2_keywords :open if respond_to?(:ruby2_keywords, true)
  end
end
