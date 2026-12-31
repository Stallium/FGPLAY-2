# platform_compat.rb
# Engine-level platform compatibility layer.
# Auto-loaded before game scripts to ensure compatibility.
# Game-specific patches live in separate files (e.g. pokemon_compat.rb).

begin
  require 'zlib'
rescue LoadError
  # zlib is optional for some vintage games; preload continues without it.
end

# FGplay launch flags: the host writes `.fgplay-launch-flags` (key=value
# lines) next to `.certified-profile`. A game whose scripts only read
# `$joiplay` to warn that a mobile player was detected gets `joiplay=0`.
# Preloads run before mkxp_wrap.rb defines the MKXP module, so read the
# directory from the native System module first.
FGPLAY_MANAGED_DIR = begin
  if defined?(System) && System.respond_to?(:managed_config_dir)
    System.managed_config_dir.to_s
  elsif defined?(MKXP) && MKXP.respond_to?(:managed_config_dir)
    MKXP.managed_config_dir.to_s
  else
    ''
  end
rescue StandardError
  ''
end

FGPLAY_LAUNCH_FLAGS = begin
  flags = {}
  unless FGPLAY_MANAGED_DIR.empty?
    path = File.join(FGPLAY_MANAGED_DIR, '.fgplay-launch-flags')
    if File.exist?(path)
      File.read(path).to_s.each_line do |line|
        key, value = line.strip.split('=', 2)
        flags[key] = value.to_s if key && !key.empty?
      end
    end
  end
  flags
rescue StandardError
  {}
end
# C1 $joiplay
# Mobile-player signal. Many fangames branch on `$joiplay` to choose their
# touch-device code paths (no Discord presence, no window-size options,
# mouse minigames that resolve themselves); the certified games were
# validated with it on. The host switches it off per game with the launch
# flag `joiplay=0`. Always a real boolean, never nil: some scripts test
# `$joiplay != nil`. Keep this assignment on one line starting with the
# global: Scripts/ios-engine/test-fgplay-launch-flags.py extracts the flag
# block up to it.
$joiplay = FGPLAY_LAUNCH_FLAGS['joiplay'] != '0'

# Object#id and Object#type belong to Ruby 1.8, where every object answers
# them. Games made for it call them each frame (sprite and shadow caches), so
# `id` goes straight to the canonical implementation: same identity, and no
# deprecation warning per call. This is a behavior shim, not a stderr filter.
#
# Later Rubies leave both names to the game, and its scripts may count on it:
# `entry.respond_to?(:id) ? entry.id : entry` tells a data entry from its
# identifier, and a symbol that answers yes turns into a number. The host
# writes `objectID=0` for a game whose own Ruby is one of those.
if RUBY_VERSION >= '1.9'
  if FGPLAY_LAUNCH_FLAGS['objectID'] == '0'
    [Object, Kernel].each do |owner|
      [:id, :type].each do |name|
        owner.send(:remove_method, name) if owner.instance_methods(false).include?(name)
      end
    end
  else
    class Object
      unless method_defined?(:runner_object_id_without_deprecation)
        # rubocop:disable Style/Alias -- host contract verifies this exact alias_method bridge.
        alias_method :runner_object_id_without_deprecation, :object_id
        # rubocop:enable Style/Alias

        def id
          runner_object_id_without_deprecation
        end
      end
    end
  end
end

# --- Thread.critical / Thread.critical= no-op shims (Ruby 1.9+) ---
# Ruby 1.8 had `Thread.critical` and `Thread.critical=` to disable
# thread switching during a critical section; both were removed in
# Ruby 1.9 when the GIL was replaced by per-thread locks. Vintage
# RGSS / Pokemon Essentials code commonly wraps Marshal.load and
# save-file I/O with `Thread.critical = true` ... `Thread.critical
# = false`, expecting the methods to exist.
#
# On Ruby 1.9+ those calls now raise `NoMethodError: undefined
# method 'critical' for class 'Thread'`. The error often surfaces
# during quit / save flows where the in-game `pbExit` chain calls
# `pbSave` which sets `Thread.critical = true`, and has historically
# crashed the engine entirely (the `NoMethodError` propagates out of
# the script-eval loop, the engine's iOS shutdown path then segfaults
# because the Ruby VM is in an exception-pending state when
# SharedState::finiInstance() runs).
#
# Restore both as no-ops on every Ruby version that's missing them.
# The 1.8 cooperative-scheduling semantics don't apply under modern
# Ruby anyway; calling code only cared that the methods existed.
unless Thread.respond_to?(:critical)
  # rubocop:disable Naming/PredicateMethod -- mocking Ruby 1.8's
  # `Thread.critical` reader, which returns a Boolean but is named
  # without `?` for backwards compatibility with the 1.8 API.
  def Thread.critical
    false
  end
  # rubocop:enable Naming/PredicateMethod

  def Thread.critical=(value)
    value
  end
end

# --- exit! / Process.exit! redirect to SystemExit ---
# Ruby's `Kernel.exit!(status)` and `Process.exit!(status)` skip
# `at_exit` handlers AND ALSO bypass the engine's SystemExit
# rescue path entirely - they call `_exit(status)` directly,
# which terminates the iOS process before mkxp-z can flush
# graphics state, save the engine log, fire the
# `mkxp_setEngineTerminated` callback, or do anything else.
#
# Pokemon Essentials' `pbExit` (and its many forks - Vanguard,
# Reborn, etc.) commonly use `exit!` so the user's quit click
# bypasses the game's "press any key to confirm" splash that
# `at_exit` handlers would normally trigger. On desktop this is
# a fine UX choice; on iOS it causes the app to vanish without
# the engine even getting a chance to know the user quit.
#
# Redirect both to `Kernel.exit(status)` so the engine's
# binding-mri.cpp script-eval loop catches the SystemExit, sets
# `mkxp_setEngineExitedCleanly()`, fires the terminated callback,
# and the iOS host shows the configured "game ended" UX. The
# desktop semantics of "skip at_exit handlers" are not preserved
# - we accept that trade because no shipping iOS PE-fork relies
# on the at_exit-skipping behaviour for anything user-visible.
module Kernel
  def exit!(status = false)
    exit(status)
  end
  module_function :exit!
end

module Process
  class << self
    alias _mkxp_orig_exit_bang exit! if respond_to?(:exit!) && !method_defined?(:_mkxp_orig_exit_bang)

    def exit!(status = false)
      Kernel.exit(status)
    end
  end
end

# C2 $DEBUG, C3 Graphics::PlaneSpeedUp, C4 set_loop_points

# --- Release-mode $DEBUG ---
# RGSS1 derives $DEBUG from the editor's `debug`/`test` command-line
# argument, and Ruby can inherit it from `-d` or RUBYOPT. The mobile host
# never starts a game in editor test mode, so every game begins in release
# mode (Essentials shows its detailed error dialogs and debug menus only
# when $DEBUG is set). Game scripts may still change it later; $TEST and
# $BTEST are left alone.
$DEBUG = false

# --- Graphics::PlaneSpeedUp ---
# VX-era plugins read this flag to pick an optimised Plane path. Undefined,
# it would fall into the const_missing null stub installed further down,
# whose always-truthy answer selects the wrong branch. Declare the engine
# default explicitly; a value defined before this point wins.
if defined?(Graphics) && Graphics.instance_of?(Module)
  plane_flag_defined = if RUBY_VERSION < '1.9'
                         Graphics.const_defined?(:PlaneSpeedUp)
                       else
                         Graphics.const_defined?(:PlaneSpeedUp, false)
                       end
  Graphics.const_set(:PlaneSpeedUp, false) unless plane_flag_defined
end

# --- set_loop_points ---
# Audio-loop plugins call `set_loop_points(start, end)` from any object to
# set BGM loop markers. The engine has no such API, so the call is accepted
# and ignored. It behaves like a Kernel module function: private on every
# object, public as Kernel.set_loop_points, and any class that defines its
# own version (e.g. a game's audio handler) keeps it.
module Kernel
  unless method_defined?(:set_loop_points) || private_method_defined?(:set_loop_points)
    def set_loop_points(*_points)
      nil
    end
    module_function :set_loop_points
  end
end

# --- Native Bitmap text entry points ---
# Some third-party plugins expect Bitmap#_draw_text / Bitmap#_text_size to
# reach the engine's own text renderer, and call them from inside their own
# draw_text wrappers. Keep private handles on the native methods now, before
# any game script can wrap them; rgss_plugin_stubs.rb (postload) publishes
# the underscore names from these handles, so such a wrapper never ends up
# calling itself.
if defined?(Bitmap) && Bitmap.instance_of?(Class)
  class Bitmap
    if method_defined?(:draw_text) && !private_method_defined?(:fgplay_native_draw_text)
      alias_method :fgplay_native_draw_text, :draw_text
      private :fgplay_native_draw_text
    end
    if method_defined?(:text_size) && !private_method_defined?(:fgplay_native_text_size)
      alias_method :fgplay_native_text_size, :text_size
      private :fgplay_native_text_size
    end
  end
end

# --- Case-insensitive file probes ---
# Native mkxp bindings now handle the core Ruby File/Dir/require/load
# casefold retries through the PhysFS-backed path cache. Keep only the
# Ruby-side helpers still needed by higher-level script APIs.
unless defined?(MKXPCasefoldFS)
  module MKXPCasefoldFS
    # rubocop:disable Style/SymbolArray -- `%i` does not parse on Ruby 1.8.
    FILE_QUERY_METHODS = [
      :exist?, :directory?, :file?, :zero?, :size?,
      :readable?, :readable_real?, :world_readable?,
      :writable?, :writable_real?, :world_writable?,
      :executable?, :executable_real?,
      :owned?, :grpowned?,
      :blockdev?, :chardev?, :pipe?, :socket?, :symlink?,
      :setuid?, :setgid?, :sticky?
    ].freeze
    FILE_VALUE_METHODS = [
      :size, :atime, :ctime, :mtime, :birthtime,
      :stat, :lstat, :ftype, :realpath, :readlink
    ].freeze
    FILE_READ_METHODS = [:read, :binread, :readlines, :foreach].freeze
    # rubocop:enable Style/SymbolArray
    GLOB_META_RE = /[*?\[{]/.freeze

    module_function

    def exists?(path)
      File.exist?(path)
    rescue StandardError
      false
    end

    def desensitize(path)
      return nil unless path.is_a?(String)

      return System.desensitize(path) if defined?(System) && System.respond_to?(:desensitize)
      return MKXP.desensitize(path) if defined?(MKXP) && MKXP.respond_to?(:desensitize)

      nil
    rescue StandardError
      nil
    end

    def resolve(path)
      return nil unless path.is_a?(String)

      resolved = desensitize(path)
      return nil if resolved.nil? || resolved.empty?
      return resolved if resolved != path
      return resolved if exists?(resolved)

      nil
    rescue StandardError
      nil
    end

    def fallback(path)
      resolved = resolve(path)
      return false unless resolved

      yield(resolved)
    end

    def resolve_parent(path)
      return nil unless path.is_a?(String)

      dirname = File.dirname(path)
      return nil if dirname.nil? || dirname.empty? || dirname == '.'

      resolved_dir = resolve(dirname)
      return nil unless resolved_dir

      basename = File.basename(path)
      resolved_dir = resolved_dir.gsub(%r{[\\/]\z}, '')
      basename.empty? ? resolved_dir : "#{resolved_dir}/#{basename}"
    rescue StandardError
      nil
    end

    def rescue_existing_path(path)
      resolved = resolve(path) || resolve_parent(path)
      return nil unless resolved

      yield(resolved)
    end

    def resolve_bitmap(path)
      return nil unless path.is_a?(String)

      base = path.gsub(/\.(bmp|png|gif|jpg|jpeg)$/i, '')
      ['.png', '.gif'].each do |ext|
        resolved = resolve(base + ext)
        return resolved if resolved
      end

      nil
    end

    def remap_glob_pattern(pattern)
      return nil unless pattern.is_a?(String)
      return nil unless pattern =~ GLOB_META_RE

      wildcard_index = pattern.index(GLOB_META_RE)
      return nil unless wildcard_index

      prefix = pattern[0...wildcard_index]
      slash = [prefix.rindex('/'), prefix.rindex('\\')].compact.max
      return nil unless slash

      dirname = pattern[0...slash]
      suffix = pattern[(slash + 1)..-1]
      resolved_dir = resolve(dirname)
      return nil unless resolved_dir

      "#{resolved_dir.gsub(%r{[\\/]\z}, '')}/#{suffix}"
    rescue StandardError
      nil
    end

    def remap_glob_arg(arg)
      if arg.is_a?(Array)
        changed = false
        remapped = arg.map do |pattern|
          replacement = remap_glob_pattern(pattern)
          changed ||= !replacement.nil? && replacement != pattern
          replacement || pattern
        end
        changed ? remapped : nil
      else
        remap_glob_pattern(arg)
      end
    end
  end
end

unless defined?(MKXPSaveFS)
  module MKXPSaveFS
    module_function

    class CanonicalRootError < SecurityError; end
    class UnsafeSavePathError < SecurityError; end

    # What games call the folder of their saves: Save, SaveData, Save Data, and
    # names of their own such as "Saved Games", "Guardar" or "Partidas". Keep it
    # the same as SaveFolderName in the app and save_folder.rb on the Mac.
    SAVE_DIR_FRAGMENT = 'Sav(?:e|es|ed)(?:[ \t_-]?(?:Data|Files?|Games?))?|' \
                        'Guarda(?:r|d[oa]s?)|Partidas?(?:[ \t_-]?Guardadas?)?|' \
                        'Sauvegardes?|Salvataggi?o?'.freeze
    SAVE_DIR_RE = /\A(?:#{SAVE_DIR_FRAGMENT})\z/i.freeze
    SAVE_SUBDIR_RE = %r{\A(?:\./)?(?:#{SAVE_DIR_FRAGMENT})/?\z}i.freeze
    SAVE_SUBDIR_GLOB_RE = %r{\A(#{SAVE_DIR_FRAGMENT})(/.+)\z}i.freeze
    # The key bindings, and the unfinished file of a save that was cut short.
    ENGINE_DIR_ENTRY_RE = /\A(?:keybindings\.mkxp\d+|\..+\.fgplay-tmp)\z/.freeze

    def root
      return @mkxp_save_root_memo if defined?(@mkxp_save_root_memo) && @mkxp_save_root_memo

      return nil unless defined?(System) && System.respond_to?(:data_directory)

      dir = System.data_directory.to_s
      return nil if dir.empty?

      @mkxp_save_root_memo = dir.gsub(%r{[\\/]+\z}, '')
    rescue StandardError
      nil
    end

    def normalize_path(path)
      normalized = path.strip.gsub('\\', '/')
      # Some Essentials games build their save path from `pwd = "."`, which
      # produces `./Game.rxdata`. Treat repeated current-directory prefixes as
      # lexical noise so the save still lands in the host-owned UserData root.
      # Parent traversal and absolute paths deliberately remain untouched.
      normalized = normalized.sub(%r{\A(?:\./)+}, '')
      # System.data_directory ends in "/", and Essentials 19 adds "/Game.rxdata".
      normalized.gsub(%r{([^/])/{2,}}, '\1/')
    end

    def save_dir_name?(name)
      name =~ SAVE_DIR_RE ? true : false
    end

    # The names that only ever mean the save folder. Under any other one, what
    # the game brings with it can still be read.
    def host_owned_save_dir?(name)
      case name.downcase.gsub("\t", ' ')
      when 'save', 'save data', 'savedata' then true
      else false
      end
    end

    def save_filename?(name)
      lower = name.downcase
      return true if lower =~ /\A(?:save\d+|game)\.(?:rxdata|rvdata|rvdata2)\z/
      return true if lower.end_with?('.rxdata', '.rvdata', '.rvdata2')
      return true if lower.end_with?('.bak')

      false
    end

    def save_directory_path?(path)
      return false unless path.is_a?(String)

      normalize_path(path) =~ SAVE_SUBDIR_RE
    end

    def engine_internal_entry?(name)
      return false unless name.is_a?(String)

      name =~ ENGINE_DIR_ENTRY_RE
    end

    def filter_dir_entries(entries)
      return entries unless entries.respond_to?(:reject)

      entries.reject { |entry| engine_internal_entry?(entry) }
    end

    # Bare save filenames only (legacy behaviour).
    def candidate?(path)
      return false unless path.is_a?(String)

      stripped = normalize_path(path)
      return false if stripped.empty?
      return false if stripped.start_with?('/', '~')
      return false if stripped =~ /\A[A-Za-z]:/
      return false if stripped.include?('/')

      save_filename?(stripped)
    end

    def normalized_relative_parts(path)
      return nil unless path.is_a?(String)

      stripped = normalize_path(path)
      return nil if stripped.empty?
      return nil if stripped.start_with?('/', '~')
      return nil if stripped =~ /\A[A-Za-z]:/

      parts = stripped.split('/')
      return nil if parts.any? { |part| part.empty? || part == '.' || part == '..' }

      parts
    end

    def save_relative_path?(path)
      parts = normalized_relative_parts(path)
      return false unless parts

      return true if parts.length == 1 && (save_filename?(parts[0]) || save_dir_name?(parts[0]))
      return true if parts.length >= 2 && save_dir_name?(parts[0])

      false
    end

    def explicit_save_directory_path?(normalized)
      first = normalized.split('/').first
      first && host_owned_save_dir?(first)
    end

    def unsafe_save_path?(path)
      return false unless path.is_a?(String)

      stripped = normalize_path(path)
      parts = stripped.split('/')
      save_prefix = parts[0] && host_owned_save_dir?(parts[0])
      save_prefix && parts.any? { |part| part.empty? || part == '.' || part == '..' }
    end

    def ensure_root_directory!
      base = root
      raise CanonicalRootError, 'canonical UserData directory is unavailable' unless base

      if File.respond_to?(:symlink?) && File.symlink?(base)
        raise CanonicalRootError, 'canonical UserData directory cannot be a symlink'
      end

      unless File.directory?(base)
        begin
          if Dir.respond_to?(:_mkxp_orig_mkdir)
            Dir._mkxp_orig_mkdir(base)
          else
            Dir.mkdir(base)
          end
        rescue Errno::EEXIST
          # Another engine operation created the canonical directory first.
        end
      end

      raise CanonicalRootError, 'canonical UserData directory is not a directory' unless File.directory?(base)

      base
    end

    def target_within_root?(target, base)
      expanded_target = File.expand_path(target)
      expanded_base = File.expand_path(base)
      expanded_target == expanded_base || expanded_target.start_with?("#{expanded_base}/")
    end

    def target_contains_symlink?(target, base)
      expanded_target = File.expand_path(target)
      expanded_base = File.expand_path(base)
      return true unless target_within_root?(expanded_target, expanded_base)

      relative = expanded_target == expanded_base ? '' : expanded_target[(expanded_base.length + 1)..-1]
      cursor = expanded_base
      relative.to_s.split('/').each do |component|
        cursor = File.join(cursor, component)
        break unless orig_exist?(cursor) || File.symlink?(cursor)

        return true if File.symlink?(cursor)
      end
      false
    end

    def validate_target!(target, base)
      unless target_within_root?(target, base)
        raise UnsafeSavePathError, 'save path escapes canonical UserData directory'
      end
      raise UnsafeSavePathError, 'save path traverses a symlink' if target_contains_symlink?(target, base)

      target
    end

    def needs_save_remap?(normalized, base)
      return true if save_relative_path?(normalized)
      return true if base && normalized.start_with?("#{base}/")

      false
    end

    def remap_base_for(normalized)
      return ensure_root_directory! if save_relative_path?(normalized)

      root
    end

    def flatten_save_relative(relative)
      parts = relative.split('/')
      if parts.length == 1
        return '' if save_dir_name?(parts[0])

        return parts[0]
      end
      return parts[1..-1].join('/') if save_dir_name?(parts[0])

      relative
    end

    def orig_exist?(path)
      return FileTest._mkxp_orig_exist(path) if defined?(FileTest) && FileTest.respond_to?(:_mkxp_orig_exist)
      return File._mkxp_orig_exist(path) if File.respond_to?(:_mkxp_orig_exist)

      false
    rescue StandardError
      false
    end

    # Windows reads "\" as a separator, and games build paths that way:
    # ENV['TEMP'] + "\\tempscreen.bmp" is written by the rubyscreen bridge
    # and then opened, loaded as a Bitmap and deleted. A name that already
    # exists with a literal backslash (written before this rule) keeps it.
    def windows_path(path)
      return path unless path.is_a?(String) && path.include?('\\')
      return path if orig_exist?(path)

      path.tr('\\', '/')
    end

    # Where to load a picture from. The thumbnail a game writes beside a save
    # is in UserData; one that came in the game's own Save folder is not.
    def picture_path(path)
      path = windows_path(path)
      return path unless save_relative_path?(path)

      saved = path_for(path)
      orig_exist?(saved) ? saved : path
    end

    def remap_to_userdata(normalized, base)
      if normalized.start_with?("#{base}/")
        tail = normalized[(base.length + 1)..-1]
        flattened = flatten_save_relative(tail)
        return base if flattened.empty?

        return "#{base}/#{flattened}"
      end

      if save_relative_path?(normalized)
        flattened = flatten_save_relative(normalized)
        return base if flattened.empty?

        return "#{base}/#{flattened}"
      end

      nil
    end

    # Remap Windows-style save paths into per-game UserData/. Explicit Save,
    # SaveData and Save Data paths never fall back beside the imported game.
    # Bare legacy save names retain their read-only starter-save fallback.
    def path_for(path)
      return path unless path.is_a?(String)

      path = windows_path(path)
      stripped = path.strip
      return path if stripped.empty?

      normalized = normalize_path(stripped)
      return path if normalized =~ /\A[A-Za-z]:/
      raise UnsafeSavePathError, 'unsafe relative save path' if unsafe_save_path?(normalized)

      base = remap_base_for(normalized)
      return path unless base
      return path unless needs_save_remap?(normalized, base)

      remapped = remap_to_userdata(normalized, base)
      return path unless remapped

      validate_target!(remapped, base)

      return remapped if orig_exist?(remapped)
      # Explicit Save/, SaveData/ and Save Data/ paths are host-owned. Never
      # fall back to a same-named directory beside the imported game.
      return remapped if explicit_save_directory_path?(normalized)
      return normalized if orig_exist?(normalized)

      remapped
    rescue CanonicalRootError, UnsafeSavePathError
      raise
    rescue StandardError
      path
    end

    def glob_for(pattern)
      return nil unless pattern.is_a?(String)

      normalized = normalize_path(pattern)
      raise UnsafeSavePathError, 'unsafe relative save glob' if unsafe_save_path?(normalized)

      base = root
      return nil unless base

      return nil if normalized.empty?

      if (match = SAVE_SUBDIR_GLOB_RE.match(normalized))
        tail = match[2].sub(%r{\A/}, '')
        return "#{base}/#{tail}"
      end

      return "#{base}/#{normalized}" if candidate?(normalized)

      nil
    end

    def dir_target(path)
      return nil unless path.is_a?(String)

      normalized = normalize_path(path)
      raise UnsafeSavePathError, 'unsafe relative save path' if unsafe_save_path?(normalized)
      return nil unless save_relative_path?(normalized)

      base = ensure_root_directory!
      target = remap_to_userdata(normalized, base)
      return validate_target!(target, base) if target

      nil
    end

    def canonical_root_target?(path)
      return false unless path.is_a?(String)

      base = root
      return false unless base

      File.expand_path(path) == File.expand_path(base)
    rescue StandardError
      false
    end

    def normalize_glob_results(result, pattern)
      return result unless result.respond_to?(:map)

      base = root
      return result unless base

      normalized_pattern = normalize_path(pattern)
      save_subdir = SAVE_SUBDIR_GLOB_RE.match(normalized_pattern)
      normalized_prefix = "#{base}/"
      dir_prefix = save_subdir ? save_subdir[1] : nil

      mapped = result.map do |entry|
        rel = if entry.start_with?(normalized_prefix)
                entry[normalized_prefix.length..-1] || entry
              else
                entry
              end
        next nil if engine_internal_entry?(rel)

        if dir_prefix
          "#{dir_prefix}/#{rel}"
        else
          rel
        end
      end
      mapped.compact
    end
  end
end

# Pokemon Essentials' `pbResolveBitmap` relies on `pbTryString`, which probes a
# candidate path and returns the ORIGINAL string on success. On Windows that is
# fine because later opens are also case-insensitive; on iOS we need the real
# mixed-case path for callers that keep using the returned filename.
unless Object.respond_to?(:_mkxp_casefold_orig_method_added, true)
  class << Object
    alias _mkxp_casefold_orig_method_added method_added

    # rubocop:disable Lint/MissingSuper -- this callback must invoke the aliased
    # original hook so the same code parses on Ruby 1.8.
    # rubocop:disable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength, Metrics/PerceivedComplexity
    # rubocop:disable Naming/VariableName -- preserve upstream Pokemon method names.
    def method_added(name)
      _mkxp_casefold_orig_method_added(name)

      case name
      when :pbTryString
        return if @_mkxp_wrapping_pbTryString

        @_mkxp_wrapping_pbTryString = true
        original_method = instance_method(:pbTryString)

        define_method(:pbTryString) do |x|
          result = original_method.bind(self).call(x)
          return result unless x.is_a?(String)

          resolved = MKXPCasefoldFS.resolve(x)
          return result unless resolved

          if result.nil?
            retried = original_method.bind(self).call(resolved)
            if retried.nil?
              result
            else
              if defined?(System)
                System.puts("[platform_compat] pbTryString casefold hit: #{x} -> #{resolved}")
              end
              resolved
            end
          else
            # Successful normalized probes are the hot path during map loads.
            # Only log the exceptional casefold retry above to keep stdout from
            # perturbing frame pacing on device.
            resolved
          end
        end

        private :pbTryString
      when :pbResolveBitmap
        return if @_mkxp_wrapping_pbResolveBitmap

        @_mkxp_wrapping_pbResolveBitmap = true
        original_method = instance_method(:pbResolveBitmap)

        define_method(:pbResolveBitmap) do |*args|
          result = original_method.bind(self).call(*args)
          return result if result.is_a?(Bitmap)

          x = args[0]
          resolved = MKXPCasefoldFS.resolve_bitmap(x)
          path = resolved || result
          return nil if path.nil?
          return nil if path.is_a?(String) && path.empty?

          if resolved
            if result.nil?
              if defined?(System)
                System.puts("[platform_compat] pbResolveBitmap casefold hit: #{x} -> #{resolved}")
              end
            elsif result != resolved
              if defined?(System)
                System.puts("[platform_compat] pbResolveBitmap normalized: #{x} -> #{resolved}")
              end
            end
          end
          path
        end
        ruby2_keywords(:pbResolveBitmap) if respond_to?(:ruby2_keywords, true)

        private :pbResolveBitmap
      end
    ensure
      @_mkxp_wrapping_pbTryString = false if name == :pbTryString
      @_mkxp_wrapping_pbResolveBitmap = false if name == :pbResolveBitmap
    end
    # rubocop:enable Naming/VariableName
    # rubocop:enable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength, Metrics/PerceivedComplexity
    # rubocop:enable Lint/MissingSuper
  end

  System.puts '[platform_compat] pbTryString casefold hook armed' if defined?(System)
  System.puts '[platform_compat] pbResolveBitmap casefold hook armed' if defined?(System)
end

# --- Process spawning neutralization ---
# fork()/exec() are forbidden on iOS and cause immediate SIGKILL.
# Neutralize all process-spawning methods at the engine level.
module Kernel
  # Process-spawning methods are no-ops on iOS: fork/exec would be
  # killed by the sandbox and system("game.exe") only makes sense on
  # Windows. Return nil so games keep running; real exec() would
  # terminate the process but that's the entire iOS app here, so a
  # silent no-op is the safer default.
  def system(*_args)
    nil
  end

  def exec(*_args)
    nil
  end

  def fork(*_args)
    nil
  end

  def spawn(*_args)
    nil
  end
  module_function :system, :exec, :fork, :spawn
end

# C5 Windows environment, C6 Float operators

# --- Windows environment variables ---
# Windows-era scripts build paths from ENV: Essentials looks for a writable
# save folder under LOCALAPPDATA/APPDATA, writes temporary screenshots, WAVs
# and converted GIFs under TEMP (and may Dir.chdir there), derives the fonts
# folder from SystemRoot/windir and expands %VARIABLE% registry values. With
# those unset the game dies on `nil + "\\..."`. Give the process a plausible
# Windows environment that stays inside the game's sandbox: TEMP/TMP name
# the process temporary folder and every profile/system folder names the
# per-game data directory. A variable that already exists (even empty) is
# kept, nothing is created on disk, and neither MKXP nor Win32API is needed
# (neither exists yet).
lambda do
  usable_directory = lambda do |candidate|
    path = candidate.to_s
    path = path[0...-1] while path.length > 1 && path[-1, 1] == '/'
    !path.empty? && File.directory?(path) && File.writable?(path) ? path : nil
  end

  temp_candidates = []
  if Dir.respond_to?(:tmpdir)
    begin
      temp_candidates << Dir.tmpdir
    rescue StandardError
      # Fall through to the POSIX locations below.
    end
  end
  temp_candidates << ENV['TMPDIR'] << '/tmp'
  temp_dir = nil
  temp_candidates.each do |candidate|
    temp_dir ||= usable_directory.call(candidate)
  end
  temp_dir ||= '/tmp'

  data_dir = begin
    defined?(System) && System.respond_to?(:data_directory) ? System.data_directory.to_s : ''
  rescue StandardError
    ''
  end
  data_dir = File.join(temp_dir, 'UserData') if data_dir.empty?
  # Windows gives these folders without a final separator.
  data_dir = data_dir[0...-1] while data_dir.length > 1 && data_dir[-1, 1] == '/'

  cores = 0
  if defined?(Etc) && Etc.respond_to?(:nprocessors)
    begin
      cores = Etc.nprocessors.to_i
    rescue StandardError
      cores = 0
    end
  end
  cores = 4 if cores < 1

  # The processor triple is a coherent Windows-style description of a
  # generic x86 CPU (family 6, model 158, stepping 10); REVISION packs the
  # model in the high byte and the stepping in the low byte.
  windows_environment = [
    ['TEMP', temp_dir], ['TMP', temp_dir],
    ['APPDATA', data_dir], ['LOCALAPPDATA', data_dir],
    ['SystemRoot', data_dir], ['windir', data_dir],
    ['USERPROFILE', data_dir], ['ALLUSERSPROFILE', data_dir], ['HOMEPATH', data_dir],
    ['HOMEDRIVE', ''], ['PATH', ''], ['PATHEXT', ''],
    ['COMPUTERNAME', 'RPGMakerRunner'], ['USERDOMAIN', 'RPGMakerRunner'],
    ['SESSIONNAME', 'RPGMakerRunner'], ['USERNAME', 'Player'],
    ['OS', 'Windows_NT'],
    ['NUMBER_OF_PROCESSORS', cores.to_s],
    ['PROCESSOR_ARCHITECTURE', 'x86'],
    ['PROCESSOR_IDENTIFIER', 'x86 Family 6 Model 158 Stepping 10, GenuineIntel'],
    ['PROCESSOR_LEVEL', '6'],
    ['PROCESSOR_REVISION', '9e0a']
  ]
  windows_environment.each do |name, value|
    ENV[name] = value unless ENV.key?(name)
  end
end.call

# --- Float ^ << >> ---
# Scripts ported from other languages write `x ^ 2` for a power and
# `x << n` / `x >> n` to scale by a power of two. Integer keeps its bitwise
# meaning for these; Float has no such operators (NoMethodError), so give it
# the arithmetic intent. The shifts always return a Float.
class Float
  unless method_defined?(:^)
    def ^(other)
      self**other
    end
  end

  unless method_defined?(:<<)
    def <<(other)
      self * (2.0**other)
    end
  end

  unless method_defined?(:>>)
    def >>(other)
      self / (2.0**other)
    end
  end
end

# --- MKXP module shim ---
# Some game preload scripts expect the MKXP module from Ancurio's
# original mkxp. mkxp-z uses "System" module instead.
module MKXP
  def self.zinflate(string)
    Zlib::Inflate.inflate(string)
  end

  def self.zdeflate(string, level = Zlib::DEFAULT_COMPRESSION)
    Zlib::Deflate.deflate(string, level)
  end

  def self.data_directory(*args)
    System.data_directory(*args) if defined?(System)
  end

  def self.puts(*args)
    if defined?(System)
      System.puts(*args)
    else
      Kernel.puts(*args)
    end
  end

  def self.desensitize(path)
    System.desensitize(path) if defined?(System)
  end
end

# --- Save-path remap into per-game UserData/ ---
# What reads a whole file at once: File takes these from IO.
class << IO
  %w[read binread readlines foreach].each do |name|
    next unless method_defined?(name) || private_method_defined?(name)
    next if method_defined?("_mkxp_orig_#{name}")

    # Written as text because Ruby 1.8 blocks take no block argument.
    class_eval <<-RUBY, __FILE__, __LINE__ + 1
      alias_method :_mkxp_orig_#{name}, :#{name}
      def #{name}(path, *args, &block)
        _mkxp_orig_#{name}(MKXPSaveFS.path_for(path), *args, &block)
      end
      ruby2_keywords(:#{name}) if respond_to?(:ruby2_keywords, true)
    RUBY
  end
end

class << File
  alias _mkxp_orig_open open unless method_defined?(:_mkxp_orig_open)
  alias _mkxp_orig_delete delete unless method_defined?(:_mkxp_orig_delete)
  alias _mkxp_orig_rename rename unless method_defined?(:_mkxp_orig_rename)
  alias _mkxp_orig_new new unless method_defined?(:_mkxp_orig_new)
  alias _mkxp_orig_exist exist? unless method_defined?(:_mkxp_orig_exist)
  unless method_defined?(:_mkxp_orig_exists)
    if method_defined?(:exists?) || private_method_defined?(:exists?)
      alias _mkxp_orig_exists exists?
    else
      # Ruby 3.2 removed File.exists?, but legacy RGSS scripts still call it.
      alias _mkxp_orig_exists exist?
    end
  end
  alias _mkxp_orig_file file? unless method_defined?(:_mkxp_orig_file)
  alias _mkxp_orig_directory directory? unless method_defined?(:_mkxp_orig_directory)
  alias _mkxp_orig_size size unless method_defined?(:_mkxp_orig_size)
  alias _mkxp_orig_size? size? unless method_defined?(:_mkxp_orig_size?)
  alias _mkxp_orig_zero? zero? unless method_defined?(:_mkxp_orig_zero?)
  alias _mkxp_orig_mtime mtime unless method_defined?(:_mkxp_orig_mtime)
  alias _mkxp_orig_stat stat unless method_defined?(:_mkxp_orig_stat)

  def open(path, *args, &block)
    _mkxp_orig_open(MKXPSaveFS.path_for(path), *args, &block)
  end

  def new(path, *args)
    _mkxp_orig_new(MKXPSaveFS.path_for(path), *args)
  end

  def delete(*paths)
    _mkxp_orig_delete(*paths.map { |path| MKXPSaveFS.path_for(path) })
  end

  def rename(from, to)
    _mkxp_orig_rename(MKXPSaveFS.path_for(from), MKXPSaveFS.path_for(to))
  end

  def exist?(path)
    _mkxp_orig_exist(MKXPSaveFS.path_for(path))
  end

  def exists?(path)
    _mkxp_orig_exists(MKXPSaveFS.path_for(path))
  end

  def file?(path)
    _mkxp_orig_file(MKXPSaveFS.path_for(path))
  end

  def directory?(path)
    _mkxp_orig_directory(MKXPSaveFS.path_for(path))
  end

  def size(path)
    _mkxp_orig_size(MKXPSaveFS.path_for(path))
  end

  def size?(path)
    _mkxp_orig_size?(MKXPSaveFS.path_for(path))
  end

  def zero?(path)
    _mkxp_orig_zero?(MKXPSaveFS.path_for(path))
  end

  def mtime(path)
    _mkxp_orig_mtime(MKXPSaveFS.path_for(path))
  end

  def stat(path)
    _mkxp_orig_stat(MKXPSaveFS.path_for(path))
  end

  ruby2_keywords :open, :new if respond_to?(:ruby2_keywords, true)
end

module FileTest
  class << self
    alias _mkxp_orig_exist exist? unless method_defined?(:_mkxp_orig_exist)
    alias _mkxp_orig_file file? unless method_defined?(:_mkxp_orig_file)
    alias _mkxp_orig_directory directory? unless method_defined?(:_mkxp_orig_directory)

    def exist?(path)
      _mkxp_orig_exist(MKXPSaveFS.path_for(path))
    end

    def file?(path)
      _mkxp_orig_file(MKXPSaveFS.path_for(path))
    end

    def directory?(path)
      _mkxp_orig_directory(MKXPSaveFS.path_for(path))
    end
  end
end

# The engine loads images only from the game's folders, so a screenshot the
# rubyscreen bridge wrote to ENV['TEMP'] cannot be loaded back from disk.
# Bitmap.new of that file gets the latest capture while the file is the one
# that was written; deleting or rewriting it ends that.
module FGplayWrittenBitmaps
  module_function

  # The engine's capture, kept before game scripts replace snap_to_bitmap
  # with their own rubyscreen.dll code (which calls TakeScreenshot).
  if defined?(Graphics) && Graphics.respond_to?(:snap_to_bitmap)
    NATIVE_SNAPSHOT = Graphics.method(:snap_to_bitmap)
  end

  def native_snapshot
    return nil unless defined?(NATIVE_SNAPSHOT)

    NATIVE_SNAPSHOT.call
  end

  def remember(path, bitmap)
    forget
    @path = File.expand_path(path)
    @stamp = stamp(@path)
    @bitmap = bitmap
  end

  def lookup(path)
    return nil unless path.is_a?(String) && @bitmap && !@bitmap.disposed?
    return nil unless File.expand_path(path) == @path && stamp(@path) == @stamp

    @bitmap
  end

  def forget
    @bitmap.dispose if @bitmap && !@bitmap.disposed?
    @bitmap = nil
    @path = nil
  end

  def stamp(path)
    [File.size(path), File.mtime(path).to_f]
  rescue StandardError
    nil
  end
end

# The engine already reads "\" in game-relative asset paths as "/"; absolute
# paths such as ENV['TEMP'] + "\\tempscreen.bmp" need the same reading. A
# picture saved beside a save is loaded from where the save went.
if defined?(Bitmap) && !Bitmap.method_defined?(:_mkxp_windows_path_initialize)
  class Bitmap
    alias_method :_mkxp_windows_path_initialize, :initialize

    def initialize(*args)
      if args.length == 1
        args[0] = MKXPSaveFS.picture_path(args[0])
        written = FGplayWrittenBitmaps.lookup(args[0])
        if written
          _mkxp_windows_path_initialize(written.width, written.height)
          blt(0, 0, written, written.rect)
          return
        end
      end
      _mkxp_windows_path_initialize(*args)
    end
  end
end

class << Dir
  alias _mkxp_orig_glob glob unless method_defined?(:_mkxp_orig_glob)
  alias _mkxp_orig_entries entries unless method_defined?(:_mkxp_orig_entries)
  alias _mkxp_orig_foreach foreach unless method_defined?(:_mkxp_orig_foreach)
  alias _mkxp_orig_open open unless method_defined?(:_mkxp_orig_open)
  alias _mkxp_orig_new new unless method_defined?(:_mkxp_orig_new)
  if (method_defined?(:children) || private_method_defined?(:children)) &&
     !method_defined?(:_mkxp_orig_children)
    alias _mkxp_orig_children children
  end
  if (method_defined?(:each_child) || private_method_defined?(:each_child)) &&
     !method_defined?(:_mkxp_orig_each_child)
    alias _mkxp_orig_each_child each_child
  end
  unless method_defined?(:_mkxp_orig_exist)
    if method_defined?(:exist?) || private_method_defined?(:exist?)
      alias _mkxp_orig_exist exist?
    else
      def _mkxp_orig_exist(path)
        FileTest._mkxp_orig_directory(path)
      end
    end
  end
  alias _mkxp_orig_mkdir mkdir unless method_defined?(:_mkxp_orig_mkdir)

  def glob(pattern, *args, &block)
    remapped = MKXPSaveFS.glob_for(pattern)
    result = _mkxp_orig_glob(remapped || pattern, *args, &block)
    return result unless remapped

    MKXPSaveFS.normalize_glob_results(result, pattern)
  end

  def entries(path = '.', *args)
    target = MKXPSaveFS.dir_target(path) || MKXPSaveFS.windows_path(path)
    result = _mkxp_orig_entries(target, *args)
    return MKXPSaveFS.filter_dir_entries(result) if MKXPSaveFS.save_directory_path?(path)

    result
  end

  def open(path = '.', *args, &block)
    target = MKXPSaveFS.dir_target(path) || MKXPSaveFS.windows_path(path)
    _mkxp_orig_open(target, *args, &block)
  end

  def new(path = '.', *args)
    target = MKXPSaveFS.dir_target(path) || MKXPSaveFS.windows_path(path)
    _mkxp_orig_new(target, *args)
  end

  if method_defined?(:_mkxp_orig_children)
    def children(path = '.', *args)
      target = MKXPSaveFS.dir_target(path) || MKXPSaveFS.windows_path(path)
      result = _mkxp_orig_children(target, *args)
      return MKXPSaveFS.filter_dir_entries(result) if MKXPSaveFS.save_directory_path?(path)

      result
    end
  end

  if method_defined?(:_mkxp_orig_each_child)
    def each_child(path = '.', *args, &block)
      target = MKXPSaveFS.dir_target(path) || MKXPSaveFS.windows_path(path)
      return _mkxp_orig_each_child(target, *args, &block) unless MKXPSaveFS.save_directory_path?(path)
      return enum_for(:each_child, path, *args) unless block

      _mkxp_orig_each_child(target, *args) do |entry|
        block.call(entry) unless MKXPSaveFS.engine_internal_entry?(entry)
      end
    end
  end

  def foreach(path = '.', *args, &block)
    target = MKXPSaveFS.dir_target(path) || MKXPSaveFS.windows_path(path)
    unless block
      if MKXPSaveFS.save_directory_path?(path)
        return MKXPSaveFS.filter_dir_entries(_mkxp_orig_entries(target, *args)).each
      end

      return _mkxp_orig_foreach(target, *args)
    end

    if MKXPSaveFS.save_directory_path?(path)
      MKXPSaveFS.filter_dir_entries(_mkxp_orig_entries(target, *args)).each(&block)
    else
      _mkxp_orig_foreach(target, *args, &block)
    end
  end

  def exist?(path)
    target = MKXPSaveFS.dir_target(path)
    return _mkxp_orig_exist(target) if target

    _mkxp_orig_exist(MKXPSaveFS.windows_path(path))
  end

  def mkdir(path, *args)
    target = MKXPSaveFS.dir_target(path)
    if target
      MKXPSaveFS.ensure_root_directory!
      return 0 if MKXPSaveFS.canonical_root_target?(target)

      return _mkxp_orig_mkdir(target, *args)
    end

    _mkxp_orig_mkdir(MKXPSaveFS.windows_path(path), *args)
  end

  if respond_to?(:ruby2_keywords, true)
    ruby2_keywords :glob, :entries, :open, :new, :foreach, :mkdir
    ruby2_keywords :children if method_defined?(:children)
    ruby2_keywords :each_child if method_defined?(:each_child)
  end
end

class Dir
  alias _mkxp_orig_read read unless method_defined?(:_mkxp_orig_read)
  alias _mkxp_orig_each each unless method_defined?(:_mkxp_orig_each)
  if (method_defined?(:children) || private_method_defined?(:children)) &&
     !method_defined?(:_mkxp_orig_instance_children)
    alias _mkxp_orig_instance_children children
  end
  if (method_defined?(:each_child) || private_method_defined?(:each_child)) &&
     !method_defined?(:_mkxp_orig_instance_each_child)
    alias _mkxp_orig_instance_each_child each_child
  end

  def read
    loop do
      entry = _mkxp_orig_read
      return entry unless MKXPSaveFS.canonical_root_target?(path) &&
                          MKXPSaveFS.engine_internal_entry?(entry)
    end
  end

  def each(&block)
    return _mkxp_orig_each unless block
    return _mkxp_orig_each(&block) unless MKXPSaveFS.canonical_root_target?(path)

    _mkxp_orig_each do |entry|
      block.call(entry) unless MKXPSaveFS.engine_internal_entry?(entry)
    end
    self
  end

  if method_defined?(:_mkxp_orig_instance_children)
    def children(*args)
      result = _mkxp_orig_instance_children(*args)
      return result unless MKXPSaveFS.canonical_root_target?(path)

      MKXPSaveFS.filter_dir_entries(result)
    end
  end

  if method_defined?(:_mkxp_orig_instance_each_child)
    def each_child(*args, &block)
      return _mkxp_orig_instance_each_child(*args) unless block
      return _mkxp_orig_instance_each_child(*args, &block) unless MKXPSaveFS.canonical_root_target?(path)

      _mkxp_orig_instance_each_child(*args) do |entry|
        block.call(entry) unless MKXPSaveFS.engine_internal_entry?(entry)
      end
      self
    end
  end

  if respond_to?(:ruby2_keywords, true)
    ruby2_keywords :children if method_defined?(:children)
    ruby2_keywords :each_child if method_defined?(:each_child)
  end
end

module Kernel
  alias _mkxp_orig_load_data load_data unless method_defined?(:_mkxp_orig_load_data)
  alias _mkxp_orig_save_data save_data unless method_defined?(:_mkxp_orig_save_data)

  def load_data(path, *args)
    _mkxp_orig_load_data(MKXPSaveFS.path_for(path), *args)
  end

  def save_data(obj, path, *args)
    _mkxp_orig_save_data(obj, MKXPSaveFS.path_for(path), *args)
  end
  module_function :load_data, :save_data
end

# --- Win32 library null-stub via const_missing ---
# Win32-only library scripts (RGSS Linker, FMODEX, network loaders, etc.)
# reference constants that never get defined on iOS because DLL loading is a
# no-op (see win32_wrap.rb). Instead of adding per-library stubs, hook
# Module#const_missing so any undefined constant - top-level OR nested
# inside a partially-defined module like Berka::NetErrorErr - resolves to
# a safe stub rather than raising NameError.
#
# Two kinds of stubs are returned:
#
# 1. Constants whose name ends in Error, Err, Exception, or Failure become
#    real StandardError subclasses. This matters because games commonly
#    write `raise Berka::NetErrorErr, "msg"`; the raised exception must
#    inherit from Exception or Ruby rejects it, and if it is NullStub the
#    alert ends up showing "IOS::NullStub" as the error message.
#
# 2. Everything else becomes IOS::NullStub, which silently absorbs any
#    method call and any nested constant lookup. This covers library
#    namespaces like FmodEx, FmodEx::System, etc.
#
# A constant that the game's own scripts define somewhere is not a missing
# library: the game is using it before its turn, and it counts on the
# NameError that Ruby raises everywhere else. Essentials, for one, asks for
# the language while its scripts are still loading and rescues the error; with
# a stub the game went on with "a class" as the chosen language.
module IOS
  class NullStub
    def self.method_missing(_name, *_args)
      self
    end

    def self.respond_to_missing?(_name, _include_private = false)
      true
    end

    def self.const_missing(_name)
      self
    end

    def self.new(*_args)
      self
    end

    # to_s/to_str return empty string so `"prefix: #{stub}"` and any implicit
    # string coercion produce clean output instead of leaking the internal
    # class name or raising TypeError on Ruby 3.x strict coercion.
    def self.to_s
      ''
    end

    def self.to_str
      ''
    end

    def self.inspect
      '#<IOS::NullStub>'
    end

    def method_missing(_name, *_args)
      nil
    end

    def respond_to_missing?(_name, _include_private = false)
      true
    end
  end

  # rubocop:disable Style/MutableConstant -- const_missing populates
  # this lazily via `ErrorStubs[key] ||= ...` (line ~437) so it can't
  # be frozen.
  ErrorStubs = {}
  # rubocop:enable Style/MutableConstant
  ERROR_SUFFIX_RE = /(?:Error|Err|Exception|Failure)\z/.freeze

  # Finds out which constants the game's scripts define, wherever the game
  # keeps them. It is worked out on the first missing constant, once.
  module GameConstants
    # Sections the engine skips when their Windows library is not there
    # (isKnownOptionalNativeScriptError in binding-mri.cpp): what they would
    # have defined really is missing, and the rest of the game needs a stub.
    SKIPPED_SECTIONS = ['RGSS Linker', 'F-Mod', 'DiscordRichPresence', 'BW_Bag',
                        'GENERATE WIKI PAGES'].freeze
    LOOSE_SCRIPTS = ['Scripts/**/*.rb', 'RGSS Scripts/**/*.rb', 'Data/Scripts/**/*.rb'].freeze
    PLUGIN_SCRIPTS = 'Data/PluginScripts.rxdata'.freeze
    PATH = '(?:::)?(?:[A-Z]\w*::)*'.freeze
    DEFINITION = /(?:^|[;=])[ \t]*(?:(?:class|module)[ \t]+#{PATH}([A-Z]\w*)|#{PATH}([A-Z]\w*)[ \t]*(?=(?:\|\|)?=(?![=~>])))|const_set[ \t(]+:?["']?([A-Z]\w*)/n.freeze

    def self.include?(name)
      @names ||= collect
      found = @names.key?(name.to_s)
      note(name, found) unless @noted.key?(name)
      found
    end

    # One line per constant: it tells a missing library from a game's mistake.
    def self.note(name, found)
      @noted[name] = true
      return unless defined?(System) && System.respond_to?(:puts)

      System.puts "[platform_compat] constant #{name}: #{found ? 'defined by the game, NameError' : 'not on iOS, stub'}"
    end
    @noted = {}

    def self.collect
      names = {}
      add_sections(names)
      add_loose_scripts(names)
      add_plugins(names)
      names
    end

    def self.add_sections(names)
      return unless $RGSS_SCRIPTS.is_a?(Array)

      $RGSS_SCRIPTS.each do |row|
        next unless row.is_a?(Array) && !SKIPPED_SECTIONS.include?(row[1])

        add_source(names, row[3])
      end
    end

    def self.add_loose_scripts(names)
      LOOSE_SCRIPTS.each do |pattern|
        Dir.glob(pattern).each do |path|
          add_source(names, File.open(path, 'rb') { |file| file.read })
        end
      end
    rescue StandardError
      nil
    end

    # [[plugin, options, [[file, deflated source], ...]], ...]
    def self.add_plugins(names)
      return unless File.file?(PLUGIN_SCRIPTS)

      load_data(PLUGIN_SCRIPTS).each do |plugin|
        plugin[2].each { |script| add_source(names, Zlib::Inflate.inflate(script[1])) }
      end
    rescue StandardError
      nil
    end

    def self.add_source(names, source)
      return unless source.is_a?(String)

      # Game scripts mix encodings; the definitions are plain ASCII.
      text = source.dup
      text.force_encoding('ASCII-8BIT') if text.respond_to?(:force_encoding)
      text = text.gsub(/^=begin.*?^=end/mn, '') if text.include?('=begin')
      text.scan(DEFINITION) { |type, constant, set| names[type || constant || set] = true }
    end

    # The error Ruby would have raised, pointing at the game's own line.
    def self.missing!(owner, name)
      path = owner.equal?(Object) ? name.to_s : "#{owner}::#{name}"
      error = NameError.new("uninitialized constant #{path}", name)
      error.set_backtrace(caller(2))
      raise error
    end
  end
end

class Module
  def const_missing(name)
    ::IOS::GameConstants.missing!(self, name) if ::IOS::GameConstants.include?(name)

    if name.to_s =~ ::IOS::ERROR_SUFFIX_RE
      key = [self, name]
      ::IOS::ErrorStubs[key] ||= begin
        klass = Class.new(StandardError)
        const_set(name, klass)
        klass
      end
    else
      ::IOS::NullStub
    end
  end
end

# --- Dir.chdir nil/empty-safety ---
# Pokemon Essentials and some plugin scripts pass nil or "" to
# Dir.chdir. nil crashes Ruby pre-2.0 outright; "" raises
# Errno::ENOENT on every Ruby version. Both are no-ops in spirit
# (the script wants "stay where you are") so we route them through
# the no-arg form, which is safe and well-defined (returns to home
# dir or no-op when called with a block on no-arg).
class << Dir
  alias _mkxp_orig_chdir chdir unless method_defined?(:_mkxp_orig_chdir)
  def chdir(dir = nil, &block)
    return _mkxp_orig_chdir(&block) if dir.nil? || dir.empty?

    # The save folder may be only in UserData.
    dir = MKXPSaveFS.dir_target(dir) || dir unless _mkxp_orig_exist(dir)
    _mkxp_orig_chdir(dir, &block)
  end
end
if defined?(System) && System.respond_to?(:puts)
  has_orig = Dir.respond_to?(:_mkxp_orig_chdir)
  System.puts "[platform_compat] Dir.chdir patch applied (orig defined? #{has_orig})"
end

# C8 DL, DL.dlopen, DL::CFunc

# --- Ruby 1.8 `dl` stand-in ---
# Old Essentials versions and some plugins reach user32/kernel32 through Ruby
# 1.8's `dl` library (`DL.dlopen('user32')['GetSystemMetrics']`, DL::CFunc)
# rather than Win32API. iOS has no DLLs, modern Ruby has no `dl`, and the
# null stub above would answer with an object that cannot be indexed. This
# module resolves every symbol to its own name and sends calls to the Win32API
# shims of win32_wrap.rb, which loads later and extends this module with
# DL::Importer / DL::Importable. Nothing here needs win32_wrap.rb at load time.
unless defined?(DL)
  module DL
    # What DL.dlopen returns: indexing it with a symbol name yields the name
    # itself, which is all DL::CFunc needs to find the matching shim.
    class Handle
      def initialize(library = '', *_flags)
        @library = library.to_s
      end

      def [](symbol, *_signature)
        symbol.to_s
      end

      def sym(symbol, *_signature)
        symbol.to_s
      end

      def close
        0
      end
    end

    def self.dlopen(library = '', *flags)
      Handle.new(library, *flags)
    end

    # Ruby 1.8's foreign-function object. Only the function name matters:
    # calls go to the Win32API shim of that name, looked up in user32 first
    # and then kernel32. Without a shim (or before win32_wrap.rb has defined
    # Win32API) a call answers 0.
    class CFunc
      SHIM_LIBRARIES = %w[user32 kernel32].freeze

      attr_reader :name

      def initialize(function, _type = 'i', *_rest)
        @name = function.to_s
        @shim = nil
        @shim_searched = false
        find_shim
      end

      def call(*args)
        find_shim unless @shim_searched
        return 0 unless @shim

        @shim.call(*args)
      end

      def to_s
        @name
      end

      def to_str
        @name
      end

      private

      # Settles on the first library whose Win32API object is backed by an
      # iOS shim. Retried on every call until Win32API exists.
      def find_shim
        return unless defined?(::Win32API)

        @shim_searched = true
        SHIM_LIBRARIES.each do |library|
          api = ::Win32API.new(library, @name)
          next unless api.instance_variable_defined?(:@mkxp_wrap_impl) &&
                      api.instance_variable_get(:@mkxp_wrap_impl)

          @shim = api
          break
        end
      rescue StandardError
        @shim = nil
      end
    end
  end
end

# --- require fallbacks for Windows FFI shims ---
module Kernel
  # C9 network requires
  # Network libraries the embedded Ruby does not build and games cannot add
  # as gems. A plugin that opens with `require 'socket'` (an online-trading
  # plugin, a Discord presence helper) would otherwise stop the evaluation of
  # every later script; such a failed require is recorded as loaded and
  # answers false. Compared with the feature exactly as requested; an entry
  # ending in '/' covers everything below it. No socket classes are defined
  # here: games that need them ship their own, with their own superclasses,
  # except `require 'socket'` in a game-online session (http_compat.rb).
  NETWORK_REQUIRE_PATHS = [
    'digest', 'discord', 'discord-rpc', 'discordrb', 'httparty', 'ipaddr',
    'json-jwt', 'jwt', 'net', 'net/', 'openssl', 'poke-api-v2', 'pokeapi',
    'resolv', 'resolv-replace', 'rest-client', 'rest_client', 'socket', 'uri',
    'websocket', 'websocket-client'
  ].freeze

  # Windows FFI bridges RGSS scripts load before calling Win32 APIs. iOS has
  # no native FFI; the Ruby shims stand in for them: Win32API (win32_wrap.rb),
  # DL / DL::Importer (above and win32_wrap.rb) and a Fiddle surface that
  # win32_wrap.rb publishes on demand. Matched case-insensitively and
  # without extension ('Win32API', 'win32api.so', 'dl/import', ...);
  # win32ole and win32/* fall through to IOS::NullStub.
  WIN32_SHIM_REQUIRE_PATHS = [
    'win32api', 'dl', 'dl/', 'fiddle', 'fiddle/', 'win32ole', 'win32/'
  ].freeze

  class << self
    # Games that bring Ruby's standard library also bring their own `require`,
    # and rubygems.rb replaces it once more: the rules here go around each.
    def method_added(name)
      super
      fgplay_wrap_require if name == :require && !@fgplay_wrapping_require
    end

    def fgplay_wrap_require
      @fgplay_wrapping_require = true
      orig_require = instance_method(:require)
      define_method(:require) do |path|
        str = path.to_s
        begin
          loaded = orig_require.bind(self).call(path)
        rescue LoadError, StandardError => e
          shim = str.gsub('\\', '/').sub(/\.(rb|so|bundle|dll)\z/i, '').downcase
          matched = e.is_a?(LoadError) && WIN32_SHIM_REQUIRE_PATHS.any? do |entry|
            entry.end_with?('/') ? shim.start_with?(entry) : shim == entry
          end
          # C9 network requires are also absorbed here. The Ruby half of one of
          # them may be there and fail without its extension (openssl.rb).
          matched ||= NETWORK_REQUIRE_PATHS.any? do |entry|
            entry.end_with?('/') ? str.start_with?(entry) : str == entry
          end
          raise e unless matched

          # Mark as loaded so future `require` calls short-circuit.
          feature = str.end_with?('.rb') ? str : "#{str}.rb"
          $LOADED_FEATURES << feature unless $LOADED_FEATURES.include?(feature)
          # In a game-online session `require 'socket'` gives the game TCPSocket
          # (http_compat.rb), and answers true like the real library.
          loaded = shim == 'socket' &&
                   Object.const_defined?(:FGplayNetworkShim) &&
                   FGplayNetworkShim.respond_to?(:provide_socket) &&
                   FGplayNetworkShim.provide_socket ? true : false
        end
        # Also reached when the certified-offline boundary answered `false`
        # for fiddle without raising.
        if defined?(Win32API_Impl) && Win32API_Impl.respond_to?(:install_require_shim)
          Win32API_Impl.install_require_shim(str)
        end
        loaded
      end
    ensure
      @fgplay_wrapping_require = false
    end
  end
  fgplay_wrap_require
end

# --- Socket class stubs ---
# Removed. Pokemon Essentials forks (Insurgence, Reborn) ship
# their own Sockets script that defines TCPSocket / UDPSocket /
# BasicSocket with their own class hierarchy. Pre-defining stubs
# here causes "superclass mismatch" when the game later defines
# the same class with a different parent. Games that genuinely
# need network stubs (rare on iOS where we have no real socket
# layer anyway) should ship their own.
