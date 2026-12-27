# Text input capability fixture

Run `python3 Scripts/ios-engine/test-text-input-capabilities.py` from the repository.
The runner copies the unmodified production postload adapter and fixture to a
temporary directory, then starts a fresh Ruby process for each scenario.

Coverage: absent game class; capability discovery after first update; one-copy
Unicode `ñá`; control filtering, cursor/backspace/delete and length limits;
modern sole consumer; two independent legacy owners; inactive owner releasing
only its own intent; release despite disposal failure; incomplete capability;
idempotent script loading.

Only deterministic test doubles implement `Input`, windows, cursor and desktop
API handles. A desktop API call raises, exposing a failed bypass. No games,
engine build, simulator or UIKit keyboard are exercised. Ruby 1.8 uses its
standard `jcode` support and UTF-8 KCODE; the fixture does not implement its own
Unicode splitting. Optional existing exact interpreters can be supplied with
`--ruby` or the environment variables documented by the runner. Missing Ruby
1.8/1.9/3.1 is an explicit validation gap, not a successful legacy claim.
