# pokemon_native_tilemap.rb
#
# Lets the engine draw the map in Pokemon Essentials v16 games and their
# forks. Those games ship two map renderers with the same interface:
# CustomTilemap, which repaints large bitmaps from Ruby while the camera
# scrolls (visible hitches on Apple mobile hardware), and
# SynchronizedTilemap, a thin subclass of RGSS' own Tilemap that Essentials
# avoids only because Windows' Tilemap could not hold tall tilesets. This
# engine's Tilemap can.
#
# The decision depends on the scripts, never on the game's name: the source
# of the SynchronizedTilemap classes must be, line by line, the one this
# patch was checked against, no other script may reopen them or
# TilemapLoader, and the native map must accept everything the loader hands
# over. Anything else keeps the renderer it came with.
#
# Must parse and run on Ruby 1.8.7, 1.9.3 and 3.1.

lambda do
  next if Object.const_defined?(:FGPLAY_NATIVE_TILEMAP)
  next unless defined?(TilemapLoader) && defined?(CustomTilemap) &&
              defined?(SynchronizedTilemap) &&
              defined?(SynchronizedTilemapAutotilesInternal) &&
              defined?(Tilemap) && SynchronizedTilemap.superclass == Tilemap
  next unless $RGSS_SCRIPTS.is_a?(Array)

  opening = /class[ \t]+(TilemapLoader|SynchronizedTilemap\w*)/
  synchronized = []
  loaders = 0
  $RGSS_SCRIPTS.each do |row|
    source = row.is_a?(Array) ? row[3] : nil
    next unless source.is_a?(String)
    source = source.dup
    source.force_encoding('BINARY') if source.respond_to?(:force_encoding)
    names = source.scan(opening).flatten
    loaders += names.select { |name| name == 'TilemapLoader' }.length
    next unless names.any? { |name| name != 'TilemapLoader' }

    # From the first Synchronized* class up to the next unrelated one,
    # without line endings, indentation, comments or blank lines.
    source = source[source.index('class SynchronizedTilemap') || 0, source.length]
    source.split("\n").each do |line|
      break if line =~ /^class[ \t]+(?!SynchronizedTilemap)/
      text = line.sub(/^\s*#.*$/, '').strip
      synchronized << text unless text.empty?
    end
  end

  checksum = 2166136261
  synchronized.join("\n").each_byte do |byte|
    checksum = ((checksum ^ byte) * 16777619) & 0xffffffff
  end
  unless loaders == 1 && checksum == 0xa715013d
    warn(format('fgplay_native_tilemap unavailable (loaders=%d checksum=%08x)', loaders, checksum))
    next
  end

  # The loader hands everything it is given over to the renderer. What
  # CustomTilemap takes and the native map does not is something this game
  # draws with: Essentials v17 passes the terrain tags, which put reflecting
  # water below the reflections. The native map would lose that, and the
  # assignment itself stops the game.
  handed = TilemapLoader.instance_methods(false).map { |name| name.to_s }
  missing = handed.select do |name|
    name =~ /\w=\z/ && CustomTilemap.method_defined?(name) &&
      !SynchronizedTilemap.method_defined?(name)
  end
  unless missing.empty?
    warn("fgplay_native_tilemap unavailable (the map also needs #{missing.sort.join(', ')})")
    next
  end
  Object.const_set(:FGPLAY_NATIVE_TILEMAP, true)

  # Only the choice of CustomTilemap changes; a game that asks for its
  # perspective renderer still gets it. Options screens choose again while
  # the map is open: the renderer already in use is kept, because replacing
  # it copies its autotiles from one that is about to be disposed.
  class TilemapLoader
    alias_method :fgplay_original_setClass, :setClass
    def setClass(renderer)
      renderer = SynchronizedTilemap if renderer.equal?(CustomTilemap)
      return if renderer.equal?(SynchronizedTilemap) &&
                @tilemap.instance_of?(renderer) && !@tilemap.disposed?
      fgplay_original_setClass(renderer)
    end
  end

  class SynchronizedTilemapAutotilesInternal
    # Essentials' original proxy only forwards animated autotiles. A
    # one-frame autotile therefore remains nil in the native Tilemap.
    # Forward every changed, non-nil frame and never pass a missing slot
    # to the native setter.
    def sync
      (0...7).each do |index|
        candidates = @atframes[index]
        next unless candidates && !candidates.empty?

        frame = (Graphics.frame_count / 15) % candidates.length
        candidate = candidates[frame]
        next unless candidate
        next if @atframe[index] == frame && @oldat[index].equal?(candidate)

        @oldat[index] = candidate
        @atframe[index] = frame
      end
    end
  end

  warn('fgplay_native_tilemap installed')
end.call
