# Frame stall recovery baseline

`src/display/graphics.cpp` and `src/runtime_timescale.h` are the mobile engine
sources from before the missed-frame fix (build 56 source sync). They are the
negative control for `Scripts/ios-engine/test-frame-stall-recovery.py`: the old
limiter adds an extra wait after an overdue frame, the current one must not.

Run: `python3 Scripts/ios-engine/test-frame-stall-recovery.py --baseline-source Tests/Fixtures/FrameStallBaseline/src/display/graphics.cpp --output <new dir>`
