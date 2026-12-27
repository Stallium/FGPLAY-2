# pokemon_tilemap_fix.rb
# Postload for Pokemon Essentials v13-v18 and its forks, which draw the map
# with the Ruby class CustomTilemap (script "Tilemap_XP"). Essentials v19+
# (TilemapRenderer) and RGSS2/3 have no CustomTilemap and are left alone.
#
# CustomTilemap keeps the whole tileset in one Bitmap 256 px wide and often
# tens of thousands of px tall. Anything beyond the device's texture limit
# becomes a "mega" bitmap in this engine: it stays in CPU memory, is uploaded
# piece by piece and several operations refuse it, so the map shows corrupt
# or black tiles and scrolls slowly. This patch folds such a tileset into a
# wider, shorter bitmap that fits in a normal texture -- the rows past the
# limit continue in further 256 px columns -- and makes CustomTilemap's tile
# reads translate their source rectangles to match.
#
# Fold geometry, with L the real hardware texture limit and H the largest
# multiple of 32 not above L: a 256 px wide mega tileset h px tall becomes
# ceil(h / H) columns side by side, 256 * columns wide and H tall. Source row
# y lives in column y / H, at row y - column * H; the tallest tileset that
# fits is (L / 256) * H.
#
# What is replaced: CustomTilemap#tileset=, #getRegularTile and
# #refreshLayer0 are reimplemented with the Essentials behaviour plus the
# fold; #repaintAutotiles is wrapped. Only when CustomTilemap exists at
# postload time with the Essentials methods these rely on, and only methods
# that still have the Essentials signature: a game variant with another
# signature keeps its own method, and if either tile reader is kept, no
# tileset is folded (a folded tileset read without translation would look
# corrupt). The game's own copy of everything else is untouched.
#
# $fgplay_freeze_animated_autotiles (default false): when true, animated
# autotiles stop repainting -- static water and lava, less CPU on slow
# devices. It is read on every call, so it can be switched at any time.
#
# Must parse and run on Ruby 1.8.7, 1.9 and 3.x.

$fgplay_freeze_animated_autotiles = false unless defined?($fgplay_freeze_animated_autotiles)

if defined?($MKXP) && $MKXP && Object.const_defined?(:CustomTilemap) &&
   Object.const_get(:CustomTilemap).is_a?(Class)
  lambda do
    quiet = $VERBOSE
    $VERBOSE = nil # the method replacements below are deliberate
    begin
      tilemap = Object.const_get(:CustomTilemap)
      log = lambda do |text|
        System.puts("[pokemon_tilemap_fix] #{text}") if defined?(System) && System.respond_to?(:puts)
      end
      has_method = lambda do |name|
        tilemap.method_defined?(name) || tilemap.private_method_defined?(name)
      end

      # A second evaluation of this file finds its own helper and stops.
      next if has_method.call(:fgplay_tile_source)

      needed = [:bltAutotile, :autotileFrame, :addTile, :shown?,
                :tileset=, :getRegularTile, :repaintAutotiles, :refreshLayer0]
      missing = needed.reject { |name| has_method.call(name) }.map { |name| name.to_s }
      missing << 'Animated_Autotiles_Frames' unless tilemap.const_defined?(:Animated_Autotiles_Frames)
      unless missing.empty?
        log.call("CustomTilemap left unchanged: it lacks #{missing.join(', ')}")
        next
      end

      # True when `name` still takes exactly the Essentials arguments.
      # Ruby 1.8 only exposes the arity, which cannot tell one optional
      # argument from two; later Rubies list every parameter.
      stock_signature = lambda do |name, required, optional|
        method = tilemap.instance_method(name)
        if method.respond_to?(:parameters)
          kinds = method.parameters.map { |parameter| parameter[0] }
          kinds.count(:req) == required && kinds.count(:opt) == optional &&
            (kinds - [:req, :opt, :block]).empty?
        else
          method.arity == (optional > 0 ? -(required + 1) : required)
        end
      end

      replace = {}
      [[:tileset=, 1, 0], [:getRegularTile, 2, 0],
       [:repaintAutotiles, 0, 0], [:refreshLayer0, 0, 1]].each do |name, required, optional|
        if stock_signature.call(name, required, optional)
          replace[name] = true
        else
          log.call("CustomTilemap##{name} kept: its signature differs from Essentials'")
        end
      end
      next if replace.empty?

      fold_tilesets = replace[:getRegularTile] && replace[:refreshLayer0]
      unless fold_tilesets
        log.call('tall tilesets are not folded: a tile reader of this CustomTilemap was kept')
      end

      # The real hardware limit, not the configurable Bitmap.max_size.
      texture_limit = lambda do
        limit = defined?($MKXP_MAX_TEX_SIZE) ? $MKXP_MAX_TEX_SIZE : nil
        unless limit.is_a?(Integer) && limit > 0
          limit = begin
            Bitmap.respond_to?(:max_size) ? Bitmap.max_size : nil
          rescue StandardError
            nil
          end
        end
        limit.is_a?(Integer) && limit >= 256 ? limit : nil
      end

      # Copies a 256 px wide tileset into columns `rows` px tall. Returns the
      # folded bitmap (the original is disposed), or nil when the result
      # would still be a mega bitmap.
      fold = lambda do |tileset, limit, rows|
        height = tileset.height
        columns = (height + rows - 1) / rows
        if columns * 256 > limit
          raise "pokemon_tilemap_fix: a tileset #{height} px tall cannot be folded; " \
                "the #{limit} px texture limit fits tilesets up to #{(limit / 256) * rows} px"
        end

        folded = Bitmap.new(columns * 256, rows)
        if folded.mega?
          folded.dispose
          log.call("tileset #{tileset.width}x#{height} kept unfolded: #{columns * 256}x#{rows} is still a mega bitmap")
          next nil
        end
        begin
          column = 0
          while column < columns
            top = column * rows
            span = height - top
            span = rows if span > rows
            folded.blt(column * 256, 0, tileset, Rect.new(0, top, 256, span))
            column += 1
          end
        rescue StandardError => e
          folded.dispose
          log.call("tileset #{tileset.width}x#{height} kept unfolded: #{e.class}: #{e.message}")
          next nil
        end
        folded.instance_variable_set(:@fgplay_fold_rows, rows)
        tileset.dispose
        folded
      end

      tilemap.class_eval do
        # Sets `rect` to the source of regular tile `id` (>= 384) in the
        # stored tileset, following the fold when the tileset is folded.
        def fgplay_tile_source(rect, id)
          index = id - 384
          x = (index & 7) * @tileSrcWidth
          y = (index >> 3) * @tileSrcHeight
          rows = @fgplay_tileset_fold
          if rows
            column = y / rows
            x += column << 8
            y -= column * rows
          end
          rect.set(x, y, @tileSrcWidth, @tileSrcHeight)
          rect
        end

        # Draws regular tile `id` at (x, y) of `canvas`, stretched to the
        # screen tile size when it differs from the source size. `source` and
        # `target` are scratch rects owned by the caller.
        def fgplay_draw_regular_tile(canvas, x, y, id, source, target)
          fgplay_tile_source(source, id)
          if @diffsizes
            target.set(x, y, @tileWidth, @tileHeight)
            canvas.stretch_blt(target, @tileset, source)
          else
            canvas.blt(x, y, @tileset, source)
          end
        end

        # Paints every priority-0 layer of map cell (map_x, map_y) at (x, y)
        # of `canvas`, bottom layer first: regular tiles from the tileset,
        # autotiles from the per-frame cache (built on demand).
        def fgplay_repaint_cell(canvas, map_x, map_y, x, y, source, target, whole)
          map = @map_data
          depth = map.zsize
          layer = 0
          while layer < depth
            id = map[map_x, map_y, layer]
            layer += 1
            next if !id || id < 48 || @priorities[id] != 0

            if id >= 384
              fgplay_draw_regular_tile(canvas, x, y, id, source, target)
            else
              tile = @autotileInfo[id]
              unless tile
                frame = autotileFrame(id)
                next if frame < 0

                tile = Bitmap.new(@tileWidth, @tileHeight)
                bltAutotile(tile, 0, 0, id, frame)
                @autotileInfo[id] = tile
              end
              canvas.blt(x, y, tile, whole)
            end
          end
        end
      end
      tilemap.send(:private, :fgplay_tile_source, :fgplay_draw_regular_tile, :fgplay_repaint_cell)

      if replace[:tileset=]
        # Stores the tileset (folded when it is a 256 px wide mega bitmap)
        # and asks the next update to rebuild the tile caches.
        tilemap.send(:define_method, :tileset=) do |bitmap|
          stored = bitmap
          rows = nil
          if fold_tilesets && bitmap.is_a?(Bitmap) && !bitmap.disposed?
            limit = texture_limit.call
            if limit
              column_rows = limit - limit % 32
              marked = bitmap.instance_variable_defined?(:@fgplay_fold_rows) &&
                       bitmap.instance_variable_get(:@fgplay_fold_rows)
              if marked
                # Already folded, e.g. handed over by TilemapLoader#setClass.
                rows = marked
              elsif bitmap.width == 256 && bitmap.respond_to?(:mega?) && bitmap.mega?
                folded = fold.call(bitmap, limit, column_rows)
                if folded
                  stored = folded
                  rows = column_rows
                end
              elsif bitmap.width > 256 && bitmap.width % 256 == 0 && bitmap.height == column_rows
                # Same geometry as a fold of this device.
                rows = column_rows
              end
            end
          end
          @tileset = stored
          @fgplay_tileset_fold = rows
          @tilesetChanged = true
        end
      end

      if replace[:repaintAutotiles]
        game_repaint = tilemap.instance_method(:repaintAutotiles)
        tilemap.send(:define_method, :repaintAutotiles) do
          game_repaint.bind(self).call unless $fgplay_freeze_animated_autotiles
        end
      end

      tilemap.class_eval do
        if replace[:getRegularTile]
          def getRegularTile(sprite, id)
            if @diffsizes
              tile = @regularTileInfo[id]
              unless tile
                tile = Bitmap.new(@tileWidth, @tileHeight)
                tile.stretch_blt(Rect.new(0, 0, @tileWidth, @tileHeight), @tileset,
                                 fgplay_tile_source(Rect.new(0, 0, 0, 0), id))
                @regularTileInfo[id] = tile
              end
              sprite.bitmap = tile unless sprite.bitmap.equal?(tile)
            else
              sprite.bitmap = @tileset unless sprite.bitmap.equal?(@tileset)
              fgplay_tile_source(sprite.src_rect, id)
            end
          end
        end

        if replace[:refreshLayer0]
          # Layer 0 holds every priority-0 tile of the visible area plus a
          # margin of a quarter of its size on each side. Answers true when
          # the layer took care of drawing, false when the caller must fall
          # back to individual sprites. With `autotiles` only the cells with
          # animated autotiles are repainted.
          def refreshLayer0(autotiles = false)
            if autotiles
              return true if $fgplay_freeze_animated_autotiles
              return true unless shown?
            end
            layer = @layer0
            canvas = layer.bitmap
            view = @viewport.rect
            shift_x = @ox - @oxLayer0
            shift_y = @oy - @oyLayer0
            if !autotiles && !@firsttime && !@usedsprites &&
               shift_x >= 0 && shift_x + view.width <= canvas.width &&
               shift_y >= 0 && shift_y + view.height <= canvas.height
              # What is drawn still covers the viewport: just move the window.
              if @layer0clip && @viewport.ox == 0 && @viewport.oy == 0
                layer.ox = 0
                layer.oy = 0
                layer.src_rect.set(shift_x.round, shift_y.round, view.width, view.height)
              else
                layer.ox = shift_x.round
                layer.oy = shift_y.round
                layer.src_rect.set(0, 0, canvas.width, canvas.height)
              end
              return true
            end
            map = @map_data
            map_columns = map.xsize
            map_rows = map.ysize
            tile_w = @tileWidth
            tile_h = @tileHeight

            if autotiles
              return true if @fullyrefreshedautos && @prioautotiles.empty?

              first_x = @oxLayer0 / tile_w
              first_x = 0 if first_x < 0
              first_y = @oyLayer0 / tile_h
              first_y = 0 if first_y < 0
              last_x = first_x + canvas.width / tile_w + 1
              last_x = map_columns if last_x > map_columns
              last_y = first_y + canvas.height / tile_h + 1
              last_y = map_rows if last_y > map_rows
              return true if first_x >= last_x || first_y >= last_y

              clear = Color.new(0, 0, 0, 0)
              source = Rect.new(0, 0, 0, 0)
              target = @diffsizes ? Rect.new(0, 0, 0, 0) : nil
              whole = Rect.new(0, 0, tile_w, tile_h)
              if @fullyrefreshedautos
                # The animated cells were listed when the autotiles changed
                # (as [x, y(, z)] entries or as the keys of a hash); keep the
                # ones inside the drawn area, bounds included.
                bounds = @priorect
                unless @priorectautos && bounds && bounds[0] == first_x && bounds[1] == first_y &&
                       bounds[2] == last_x && bounds[3] == last_y
                  listed = @prioautotiles
                  listed = listed.keys if listed.is_a?(Hash)
                  @priorectautos = listed.select do |cell|
                    cell[0] >= first_x && cell[0] <= last_x && cell[1] >= first_y && cell[1] <= last_y
                  end
                  @priorect = [first_x, first_y, last_x, last_y]
                end
                cells = @priorectautos
                painted = cells.length
                index = 0
                while index < painted
                  cell = cells[index]
                  index += 1
                  x = cell[0] * tile_w - @oxLayer0
                  y = cell[1] * tile_h - @oyLayer0
                  canvas.fill_rect(x, y, tile_w, tile_h, clear)
                  fgplay_repaint_cell(canvas, cell[0], cell[1], x, y, source, target, whole)
                end
                Graphics.frame_reset if painted > 500
              else
                # Large maps keep no list: scan the drawn area. Cells with an
                # animated priority-0 autotile are cleared (2000 per pass at
                # most), then every cell of the area repaints its priority-0
                # layers; past the budget the area is finished with sprites.
                depth = map.zsize
                animated = 0
                sprites_used = 0
                map_y = first_y
                while map_y <= last_y
                  map_x = first_x
                  while map_x <= last_x
                    x = map_x * tile_w - @oxLayer0
                    y = map_y * tile_h - @oyLayer0
                    layer_index = 0
                    while layer_index < depth
                      id = map[map_x, map_y, layer_index]
                      layer_index += 1
                      next if !id || id < 48 || id >= 384 || @priorities[id] != 0

                      frames = @framecount[id / 48 - 1]
                      next if !frames || frames < 2

                      animated += 1
                      canvas.fill_rect(x, y, tile_w, tile_h, clear) if animated <= 2000
                      break
                    end
                    if animated > 2000
                      layer_index = 0
                      while layer_index < depth
                        id = map[map_x, map_y, layer_index]
                        layer_index += 1
                        next if !id || id < 48 || @priorities[id] != 0

                        sprites_used = addTile(@autosprites, sprites_used, x, y, id)
                      end
                    else
                      fgplay_repaint_cell(canvas, map_x, map_y, x, y, source, target, whole)
                    end
                    map_x += 1
                  end
                  map_y += 1
                end
                Graphics.frame_reset
              end
              @usedsprites = false
              return true
            end

            return false if @usedsprites

            # Full repaint, centred on the viewport.
            @firsttime = false
            @oxLayer0 = @ox - (canvas.width >> 2)
            @oyLayer0 = @oy - (canvas.height >> 2)
            if @layer0clip
              layer.ox = 0
              layer.oy = 0
              layer.src_rect.set(canvas.width >> 2, canvas.height >> 2, view.width, view.height)
            else
              layer.ox = canvas.width >> 2
              layer.oy = canvas.height >> 2
            end
            canvas.clear
            @oxLayer0 = @oxLayer0.floor
            @oyLayer0 = @oyLayer0.floor
            first_x = @oxLayer0 / tile_w
            first_x = 0 if first_x < 0
            first_y = @oyLayer0 / tile_h
            first_y = 0 if first_y < 0
            last_x = first_x + canvas.width / tile_w + 1
            last_x = map_columns if last_x >= map_columns
            last_y = first_y + canvas.height / tile_h + 1
            last_y = map_rows if last_y >= map_rows
            if first_x < last_x && first_y < last_y
              source = Rect.new(0, 0, 0, 0)
              target = @diffsizes ? Rect.new(0, 0, 0, 0) : nil
              frame_length = self.class::Animated_Autotiles_Frames
              depth = map.zsize
              layer_index = 0
              while layer_index < depth
                map_y = first_y
                while map_y < last_y
                  y = map_y * tile_h - @oyLayer0
                  map_x = first_x
                  while map_x < last_x
                    x = map_x * tile_w - @oxLayer0
                    id = map[map_x, map_y, layer_index]
                    map_x += 1
                    next if id == 0 || @priorities[id] != 0

                    if id >= 384
                      fgplay_draw_regular_tile(canvas, x, y, id, source, target)
                    else
                      frames = @framecount[id / 48 - 1]
                      frame = frames <= 1 ? 0 : (Graphics.frame_count / frame_length) % frames
                      bltAutotile(canvas, x, y, id, frame)
                    end
                  end
                  map_y += 1
                end
                layer_index += 1
              end
              Graphics.frame_reset
            end
            true
          end
        end
      end

      limit = texture_limit.call
      replaced = [:tileset=, :getRegularTile, :refreshLayer0].select { |name| replace[name] }
      summary = "CustomTilemap patched (replaced: #{replaced.join(', ')}"
      summary << '; repaintAutotiles wrapped' if replace[:repaintAutotiles]
      summary << ')'
      if fold_tilesets && limit
        summary << "; tilesets up to #{(limit / 256) * (limit - limit % 32)} px tall fold into " \
                   "#{limit - limit % 32} px columns (texture limit #{limit} px)"
      elsif fold_tilesets
        summary << '; texture limit unknown, tilesets stay as loaded'
      end
      log.call(summary)
    ensure
      $VERBOSE = quiet
    end
  end.call
end
