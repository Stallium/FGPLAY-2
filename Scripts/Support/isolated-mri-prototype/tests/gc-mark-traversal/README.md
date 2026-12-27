# MRI18 GC table traversal regression

These tests use existing source/core receipts. They do not build the engine or app and do not duplicate production marking functions in the repository.

`run-model.py` extracts the original `mark_tbl`, `mark_set`, `mark_hash` and callbacks from the unchanged source cache named in the baseline receipt. It extracts the candidate bodies from the patched core source whose SHA256 matches its receipt. The harness uses the original `st.c` implementation and a `gc_mark` stub to record `VALUE` and `lev` and mutate one table record while its key is being marked. It compares the complete sequence against original `st_foreach` callbacks.

Coverage: null table, empty table, collisions with a safe-deletion tombstone, occupied bins with `num_entries=0`, and mutation of a hash value during key marking. It also compares the entry field declarations before/after the move from `st.c` to `st.h`. The model does not execute the Ruby collector.

```sh
python3 Scripts/Support/isolated-mri-prototype/tests/gc-mark-traversal/run-model.py \
  --baseline-receipt /private/tmp/rpgmr-core56-simulator-20261004-a/receipt.json \
  --candidate-receipt /private/tmp/rpgmr-core57-simulator-20261005-c/receipt.json \
  --output output/gc-mark-traversal-model-new
```

The normal A/C run requires all 30 sequence comparisons to agree. For the known pre-snapshot candidate B, add `--negative-receipt /private/tmp/rpgmr-core57-simulator-20261005-b/receipt.json`. That run requires 45 checks, including exactly one intentional B divergence in the record-mutation scenario. Output directories must be new; prior evidence is preserved.

`ruby-sentinels.rb` exercises real retained objects accessible only from hash keys or values, object/class instance variables, cycles, forced hash collisions, string identities, and GC during safe hash deletion. `run-ruby.py` appends it to an existing disposable MRI18 helper fixture, verifies it after each explicit collection and natural churn, and preserves lifecycle checks.

```sh
python3 Scripts/Support/isolated-mri-prototype/tests/gc-mark-traversal/run-ruby.py \
  --host output/2026-10-05-input-hud-performance/gc-profile/table-walk/gc-host \
  --benchmark-fixture output/2026-10-05-input-hud-performance/gc-profile/v2/frozen/fixture.rb \
  --core-receipt /private/tmp/rpgmr-core56-simulator-20261004-a/receipt.json \
  --core-receipt /private/tmp/rpgmr-core57-simulator-20261005-c/receipt.json \
  --simulator 1AFC9B01-EABD-4BA2-A820-1829C7BD5148 \
  --output output/gc-mark-traversal-ruby-new
```

Coordinate exclusive use of the existing dedicated simulator before the real-core run. This runner boots/shuts down it only when it was initially shut down; it does not install an app or open a game. Real-core times are excluded from performance conclusions because correctness can run alongside builds.

Verified 2026-10-05: 30 normal model checks PASS; 45 model checks including the expected B negative control PASS. Real A/C retention, GC during iteration and lifecycle checks are recorded in `output/2026-10-05-input-hud-performance/gc-profile/marking-oracles/maintained-ruby/receipt.json`. These tests were added after build57 app sources were frozen and belong to subsequent validation evidence.
