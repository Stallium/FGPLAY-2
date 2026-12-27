# Immutable filename-index regression

Run from the repository:

```sh
python3 Scripts/ios-engine/test-filename-index.py --output NEW_OUTPUT
```

Add `--benchmark` only for a short isolated lookup benchmark when other performance measurements are idle. The runner freezes the production header, builds plain and ASan/UBSan executables, and retains commands, logs, source hashes and results in a new output folder.

The fixture checks 25,217 candidate-order comparisons with the original `strncmp` and following dot/NUL rule. Its 176,519 handler-model cases cover reject-all, accept-first/middle/last, read failure, and fallback. It includes deterministic random names, already normalized UTF-8, duplicate names, ambiguous extensions, empty/missing keys, reordered lists and index rebuilds.

The optional benchmark uses 20,000 in-memory names and 5,000 queries over three passes. It measures filename selection; it does not perform PhysFS reads, asset decoding, rendering, game play, Unicode normalization or a full-engine integration test.
