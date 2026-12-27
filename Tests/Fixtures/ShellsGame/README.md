Synthetic "ShellsGame" for `scripts/postload/rgss_plugin_stubs.rb` (cases TB4–TB14). No game or plugin code is included: `scenarios.rb` declares, the way a game's plugin scripts would, some of the names the postload neutralises, and `main.rb` checks what the postload left and prints `SHELLS_CHECK` / `SHELLS_RESULT` lines.

Scenarios: `rgss3_full` (game values for Wora_NSS, MessageEnhance, KGC, ZiifSaveLayoutA, MOG Anti Lag, YSE, a thumbnail plugin and its own `_draw_text`), `rgss3_wrapper` (a `draw_text` wrapper that calls an undefined `_draw_text`, a private anti-lag hook, a looping map), `rgss2_thumbnail` (RGSS2 keeps `make_thumbnail`), `rgss1_bare` (nothing predefined) and `conflicting_shapes` (`Map_Saver` module, `Cache` class, `HN_Light` class).

Fake engine: `ThirdParty/mkxp-z-apple-mobile/tools/test_rgss_plugin_stubs.rb SCENARIO WxH WORKDIR` (all scenarios and Rubies through `Scripts/ios-engine/test-compat-scripts.py`). It also checks silence, no leaks, idempotence, native `_draw_text` routing, no `Save/` folder and the `exportBitmap` fallbacks.

Real engine: `Scripts/ios-engine/make-shells-game-fixture.py --output /new/dir` writes one project per scenario. Launch each with postloads enabled and a generic profile; the log must contain `OK rgss_plugin_stubs` and `SHELLS_RESULT ... failures=0`.
