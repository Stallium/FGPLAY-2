# Direct pointer semantic v2

`ios_direct_pointer_semantic_v2` supplements the legacy `MOUSELEFT` pulse. It
does not replace it.

## Native frame contract

- UIKit `began`, `moved`, `ended` and `cancelled` events retain their host
  `sequence`.
- Each frame event contains terminal RGSS coordinates, start RGSS coordinates
  and a `dragged` bit. Drag begins after 8 logical surface points.
- The pending queue is bounded at 64 records. `moved` records for the active
  sequence coalesce. A `began` is rejected before capture when fewer than two
  slots remain, reserving one slot for `ended` or `cancelled`. An accepted
  sequence therefore never loses its terminal event. EventThread and the
  executable saturation probe share the same header-only ring implementation;
  the probe proves 31 fast taps produce 62 rows, tap 32 fills rows 63–64 and
  the next `began` is rejected without mutation.
- `Input.update` drains the queue into an immutable frame vector. Repeated Ruby
  reads are non-destructive. The next `Input.update` replaces the vector.
- Direct coordinates and sequence events are stored independently from the
  physical SDL mouse. Physical mouse events never create semantic rows.
- Lifecycle and surface invalidation discard pre-boundary taps and publish only
  a cancellation for an active captured sequence.

Ruby reads `Input.engine_pointer_events`:

```text
[phase, x, y, start_x, start_y, sequence_string, dragged]
```

Phase values are `0=began`, `1=moved`, `2=ended`, `3=cancelled`.

## Ruby routing contract

The input layer (`scripts/postload/pokemon_input.rb`) accepts only
non-dragged `ended` rows as taps. A sequence can be claimed once.

- `SpriteWindow_Selectable` and `Window_Selectable` hit-test both the start and
  terminal point against the same item. They set `index` before arming
  `Input::C`; an active window may begin with `index == -1`. Stock RGSS1
  `Window_Selectable`, which has no VX-style `item_rect`, derives the original
  32-pixel row/column geometry from `@item_max`, `@column_max`, window bounds
  and scroll. If there is already a selected index, it also validates the
  current `cursor_rect`; `index == -1` does not require a nonstandard
  `commands` API.
- Message contexts accept a tap only inside the active message window. Both
  Kernel singleton helpers and private top-level Object methods are wrapped
  while preserving their original visibility.
- Sprite targets use viewport offset, `src_rect`, `ox`/`oy` and
  `zoom_x`/`zoom_y`. Empty `src_rect`, rotated or non-positive-zoom sprites
  fail closed. Every target/item is intersected with its visible viewport;
  hidden, disposed or zero-area viewports and off-window items fail closed.
  Window outer bounds do not apply contents scrolling; `Window#ox`/`oy` are
  used only while translating `item_rect` or the validated RGSS1 fallback.
- REALIDEA load panels, modular-menu sprites and bag pocket arrows have exact
  adapters. The arrows arm `LEFT`/`RIGHT`, never `C`.
- REALIDEA adapters require the certified profile, exact source SHA markers,
  exact class names and expected method arities. The source markers are added
  only in memory after native index/name verification and an exact SHA of the
  final effective source after `patches.json` has run, but before the Ruby
  source is converted to `VALUE` and evaluated. A configurable patch to any
  certified section therefore fails closed.
- Only a truthy REALIDEA `Game_Mouse#click?` result claims the same sequence.
  It removes a semantic button that is armed but not delivered. If the
  semantic button was already delivered, the later legacy click is suppressed.
  A false legacy result never steals a fast tap from `Window_Selectable`.
  Deduplication examines only the newest tap, requires exact RGSS cursor
  coordinates and lasts one compatibility frame—the minimum needed by the
  inspected REALIDEA `pressex?` frame N / `releaseex?` frame N+1 state machine.

## Diagnostics

Native `DIRECT_TOUCH` rows include sequence, phase, RGSS/start coordinates and
drag state. Ruby `[direct_touch]` rows include adapter, target, index and
consumed/unclaimed/cancelled state. Both use the host-configured runtime log.
The native logger stops at 2 MiB per session and writes one
`session_log_truncated` marker. It then atomically disables its enabled fast
path, so hot frames stop formatting messages or entering the logger mutex.
That fast path uses acquire/release publication, so changing or closing the log
path cannot race a lock-free read of the `FILE *`.

Focused checks:

```sh
ruby tools/test_direct_pointer_contract.rb
ruby tools/test_direct_touch_semantic_adapters.rb
ruby tools/test_realidea_direct_pointer.rb
c++ -std=c++14 -Wall -Wextra -Werror -Isrc \
  tests/direct-pointer-semantic-queue/direct-pointer-semantic-queue-probe.cpp \
  -o /tmp/direct-pointer-semantic-queue-probe
/tmp/direct-pointer-semantic-queue-probe
```
