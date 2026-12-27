# save_folder.rb
#
# RPG Maker games save beside themselves: "Save01.rvdata2", "./Game.rxdata" or
# a file in a "Save" folder. FGplay gives each game a save folder of its own
# (MKXPZ_SAVE_ROOT), which has copies, goes to iCloud and stays when the game
# is removed. This sends those saves there, with the layout of the iOS engine:
# "Save/", "SaveData/", "Save Data/" and the names games give it on their own
# ("Saved Games/", "Guardar/", "Partidas/") are the save folder itself.
#
# A save that is only in the game's own folder can still be read. Everything
# else the game does with its files stays as it was.
#
# Runs on Ruby 1.8, 1.9 and 3.1.

unless defined?(FGplaySaveFolder)
  module FGplaySaveFolder
    def self.utf8(text)
      # Ruby 1.8 has no encodings, even if a script adds `force_encoding` to it.
      return text unless text.respond_to?(:ascii_only?) && !text.ascii_only?
      return text unless ['ASCII-8BIT', 'US-ASCII'].include?(text.encoding.name)
      text.dup.force_encoding('UTF-8')
    end

    ROOT = utf8(ENV['MKXPZ_SAVE_ROOT'].to_s.sub(%r{/+\z}, ''))
    GAME = utf8(File.expand_path('.'))
    MENTIONS_SAVE = /save|guarda|partida|sauvegarde|salvatagg|\.(?:rxdata|rvdata2?|bak)\s*\z/i
    # Keep it the same as SaveFolderName in the app and platform_compat.rb on iOS.
    SAVE_DIRECTORY = /\A(?:sav(?:e|es|ed)(?:[ \t_-]?(?:data|files?|games?))?|guarda(?:r|d[oa]s?)|partidas?(?:[ \t_-]?guardadas?)?|sauvegardes?|salvataggi?o?)\z/i
    SAVE_FILE = /\.(?:rxdata|rvdata2?|bak)\z/i
    # What the engine keeps in the save folder is not one of the game's files.
    INTERNAL = /\A(?:keybindings\.mkxp\d+|\..*)\z/

    class << self
      # The full path of something inside the game's folder, or nil.
      def own_path(path)
        return nil if ROOT.empty? || ROOT == GAME || !path.is_a?(String)
        text = utf8(path.strip).tr("\\", '/')
        return nil if text.empty? || text[0, 1] == '~'
        full = File.expand_path(text)
        full == GAME || full[0, GAME.length + 1] == GAME + '/' ? full : nil
      rescue StandardError
        nil
      end

      # The place below the save folder of a save the game names in its own
      # folder ("" is the save folder itself), or nil if it is not a save.
      def place(path)
        return nil unless path.is_a?(String) && path =~ MENTIONS_SAVE
        own = own_path(path)
        return nil if own.nil? || own == GAME
        parts = own[(GAME.length + 1)..-1].split('/')
        return parts[1..-1].join('/') if parts[0] =~ SAVE_DIRECTORY
        parts.length == 1 && parts[0] =~ SAVE_FILE ? parts[0] : nil
      rescue StandardError
        nil
      end

      # The app leaves a link where it finds a save in the game's folder.
      # It says which file the game was using.
      def linked(own)
        return nil unless File.symlink?(own)
        file = File.expand_path(File.readlink(own), File.dirname(own))
        file[0, ROOT.length + 1] == ROOT + '/' ? file : nil
      end

      def saved_path(place, own)
        linked(own) || (place.empty? ? ROOT : "#{ROOT}/#{place}")
      end

      # The methods below use the originals (`fgplay_…`) of the ones replaced
      # further down.
      def there?(path)
        File.fgplay_exist_p(path)
      end

      def reading(path)
        place = place(path)
        return path unless place
        own = own_path(path)
        saved = saved_path(place, own)
        !there?(saved) && there?(own) ? path : saved
      end

      # `keeps`: the file is not written from scratch.
      def writing(path, keeps = false)
        place = place(path)
        return path unless place
        own = own_path(path)
        saved = saved_path(place, own)
        make_directory(File.dirname(saved)) if File.fgplay_directory_p(File.dirname(own))
        copy(own, saved) if keeps && !there?(saved) && File.fgplay_file_p(own)
        saved
      end

      def opening(path, mode)
        mode = mode[:mode] || mode[:flags] if mode.is_a?(Hash)
        case mode
        when String
          mode =~ /[wa+]/ ? writing(path, mode !~ /w/) : reading(path)
        when Integer
          changes = File::WRONLY | File::RDWR | File::APPEND | File::CREAT | File::TRUNC
          mode & changes == 0 ? reading(path) : writing(path, mode & File::TRUNC == 0)
        else
          reading(path)
        end
      end

      # Every file that answers to that name.
      def copies(path)
        place = place(path)
        return [path] unless place
        own = own_path(path)
        saved = saved_path(place, own)
        found = [saved, own].uniq.select { |file| there?(file) || File.symlink?(file) }
        found.empty? ? [saved] : found
      end

      def make_directory(path)
        return if File.fgplay_directory_p(path)
        make_directory(File.dirname(path))
        Dir.fgplay_mkdir(path)
      end

      def copy(from, to)
        File.fgplay_open(from, 'rb') do |source|
          File.fgplay_open(to, 'wb') { |target| target.write(source.read) }
        end
      end

      def rename(from, to)
        source = reading(from)
        target = writing(to)
        begin
          File.fgplay_rename(source, target)
        rescue Errno::EXDEV
          raise unless place(from) || place(to)
          copy(source, target)
          File.fgplay_unlink(source)
        end
        # The one that came with the game must not take its place.
        if place(from)
          own = own_path(from)
          File.fgplay_unlink(own) if (there?(own) || File.symlink?(own)) && own != own_path(to)
        end
        0
      end

      # What `Dir.entries` and the like must add to what they find.
      def saved_names(path)
        if own_path(path) == GAME
          names_in(ROOT).select { |name| name =~ SAVE_FILE }
        elsif (place = place(path))
          names_in(place.empty? ? ROOT : "#{ROOT}/#{place}")
        end
      end

      def names_in(directory)
        return [] unless File.fgplay_directory_p(directory)
        Dir.fgplay_entries(directory).reject { |name| name =~ INTERNAL }
      end

      # The names in a directory, wherever they are; nil to do as always.
      def names(path)
        saved = saved_names(path)
        return nil unless saved
        own = own_path(path)
        inside = File.fgplay_directory_p(own)
        return nil unless inside || File.fgplay_directory_p(reading(path))
        (['.', '..'] + (inside ? Dir.fgplay_entries(own) : []) + saved).uniq
      end

      def glob(pattern, flags)
        own = own_path(pattern)
        return [] if own.nil? || own == GAME
        parts = own[(GAME.length + 1)..-1].split('/')
        if parts[0] =~ SAVE_DIRECTORY && parts.length > 1
          rest = parts[1..-1].join('/')
        elsif parts.length == 1
          rest = parts[0]
        else
          return []
        end
        text = pattern.strip.tr("\\", '/')
        prefix = text[-rest.length, rest.length] == rest ? text[0, text.length - rest.length] : ''
        names = Dir.fgplay_glob("#{ROOT}/#{rest}", flags).map { |file| file[(ROOT.length + 1)..-1] }
        names = names.select { |name| name =~ SAVE_FILE } if parts.length == 1
        names.reject { |name| File.basename(name) =~ INTERNAL }.map { |name| prefix + name }
      end
    end

    # Methods whose first argument is a file to look at.
    LOOKS = %w[exist? exists? file? directory? size size? zero? empty? readable? writable?
               executable? mtime atime ctime birthtime stat lstat ftype
               read binread readlines foreach]

    # Written as text because Ruby 1.8 blocks take no block argument.
    def self.watch(owner, names, how = 'FGplaySaveFolder.reading(path)')
      names.each do |name|
        eigenclass = class << owner; self; end
        next unless owner.respond_to?(name)
        kept = "fgplay_#{name.sub('?', '_p')}"
        next if owner.respond_to?(kept)
        eigenclass.class_eval <<-RUBY, __FILE__, __LINE__ + 1
          alias_method :#{kept}, :#{name}
          def #{name}(path, *args, &block)
            #{kept}(#{how}, *args, &block)
          end
          ruby2_keywords(:#{name}) if respond_to?(:ruby2_keywords, true)
        RUBY
      end
    end
  end

  class << Dir
    alias_method :fgplay_entries, :entries
    alias_method :fgplay_glob, :glob
    alias_method :fgplay_mkdir, :mkdir
    alias_method :fgplay_chdir, :chdir

    def glob(pattern, *args, &block)
      return fgplay_glob(pattern, *args, &block) if !pattern.is_a?(String) || args.last.is_a?(Hash)
      found = fgplay_glob(pattern, *args)
      saved = FGplaySaveFolder.glob(pattern, args[0] || 0)
      found = (found + saved).uniq.sort unless saved.empty?
      return found unless block
      found.each(&block)
      nil
    end

    def [](*patterns)
      return fgplay_glob(patterns) if patterns.last.is_a?(Hash)
      patterns.flatten.map { |pattern| glob(pattern) }.flatten
    end

    def mkdir(path, *args)
      place = FGplaySaveFolder.place(path)
      return fgplay_mkdir(path, *args) unless place
      return 0 if place.empty?
      fgplay_mkdir(FGplaySaveFolder.writing(path), *args)
    end

    def chdir(*args, &block)
      place = FGplaySaveFolder.place(args[0])
      if place && File.fgplay_directory_p(FGplaySaveFolder.reading(args[0]))
        FGplaySaveFolder.make_directory(FGplaySaveFolder.own_path(args[0]))
      end
      fgplay_chdir(*args, &block)
    end

    def entries(path, *args)
      FGplaySaveFolder.names(path) || fgplay_entries(path, *args)
    end

    alias_method :fgplay_foreach, :foreach
    def foreach(path, *args, &block)
      names = FGplaySaveFolder.names(path)
      return fgplay_foreach(path, *args, &block) unless names
      return names.each unless block
      names.each(&block)
      nil
    end

    if method_defined?(:children)
      alias_method :fgplay_children, :children
      def children(path, *args)
        names = FGplaySaveFolder.names(path)
        names ? names - ['.', '..'] : fgplay_children(path, *args)
      end
    end

    if method_defined?(:each_child)
      alias_method :fgplay_each_child, :each_child
      def each_child(path, *args, &block)
        names = FGplaySaveFolder.names(path)
        return fgplay_each_child(path, *args, &block) unless names
        return (names - ['.', '..']).each unless block
        (names - ['.', '..']).each(&block)
        nil
      end
    end

    [:rmdir, :delete, :unlink].each do |name|
      alias_method "fgplay_#{name}", name
      class_eval <<-RUBY, __FILE__, __LINE__ + 1
        def #{name}(path)
          return 0 if FGplaySaveFolder.place(path) == ''
          fgplay_#{name}(FGplaySaveFolder.reading(path))
        end
      RUBY
    end

    if respond_to?(:ruby2_keywords, true)
      ruby2_keywords(:glob, :[], :entries, :foreach)
      ruby2_keywords(:children) if method_defined?(:children)
      ruby2_keywords(:each_child) if method_defined?(:each_child)
    end
  end

  class << File
    [:delete, :unlink].each do |name|
      alias_method "fgplay_#{name}", name
      class_eval <<-RUBY, __FILE__, __LINE__ + 1
        def #{name}(*paths)
          paths.each { |path| fgplay_#{name}(*FGplaySaveFolder.copies(path)) }
          paths.length
        end
      RUBY
    end

    alias_method :fgplay_rename, :rename
    def rename(from, to)
      FGplaySaveFolder.rename(from, to)
    end

    [:chmod, :utime].each do |name|
      fixed = name == :chmod ? 1 : 2
      alias_method "fgplay_#{name}", name
      class_eval <<-RUBY, __FILE__, __LINE__ + 1
        def #{name}(*args)
          paths = args[#{fixed}..-1].map { |path| FGplaySaveFolder.reading(path) }
          fgplay_#{name}(*(args[0, #{fixed}] + paths))
        end
      RUBY
    end
  end

  FGplaySaveFolder.watch(Dir, %w[open new exist? exists? empty?])
  FGplaySaveFolder.watch(FileTest, FGplaySaveFolder::LOOKS)
  FGplaySaveFolder.watch(File, FGplaySaveFolder::LOOKS)
  FGplaySaveFolder.watch(File, %w[truncate], 'FGplaySaveFolder.writing(path, true)')
  FGplaySaveFolder.watch(File, %w[open new], 'FGplaySaveFolder.opening(path, args[0])')
  FGplaySaveFolder.watch(File, %w[write binwrite], 'FGplaySaveFolder.writing(path, args.length > 1)')
  FGplaySaveFolder.watch(IO, %w[read binread readlines foreach])
  FGplaySaveFolder.watch(IO, %w[write binwrite], 'FGplaySaveFolder.writing(path, args.length > 1)')
  if defined?(Zlib::GzipReader)
    FGplaySaveFolder.watch(Zlib::GzipReader, %w[open])
    FGplaySaveFolder.watch(Zlib::GzipWriter, %w[open], 'FGplaySaveFolder.writing(path)')
  end

  # The thumbnail a game writes beside a save is loaded from where it went. A
  # picture that came in the game's own Save folder stays there.
  if defined?(Bitmap)
    class Bitmap
      alias_method :fgplay_saved_initialize, :initialize
      def initialize(*args)
        if args.length == 1 && FGplaySaveFolder.place(args[0])
          saved = FGplaySaveFolder.reading(args[0])
          args[0] = saved if FGplaySaveFolder.there?(saved)
        end
        fgplay_saved_initialize(*args)
      end
    end
  end

  module Kernel
    alias_method :fgplay_open, :open
    alias_method :fgplay_load_data, :load_data
    alias_method :fgplay_save_data, :save_data

    def open(path, *args, &block)
      return fgplay_open(path, *args, &block) unless FGplaySaveFolder.place(path)
      File.open(path, *args, &block)
    end

    def load_data(path, *args)
      fgplay_load_data(FGplaySaveFolder.reading(path), *args)
    end

    def save_data(object, path)
      fgplay_save_data(object, FGplaySaveFolder.writing(path))
    end

    ruby2_keywords(:open) if respond_to?(:ruby2_keywords, true)
    module_function :open, :load_data, :save_data
    private :fgplay_open, :fgplay_load_data, :fgplay_save_data
  end
end
