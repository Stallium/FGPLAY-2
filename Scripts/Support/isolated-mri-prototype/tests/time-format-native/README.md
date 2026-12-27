# Explicit-context formatter native test

The driver links the real frozen private Darwin-derived formatter and TZ context. The oracle uses public Darwin strftime_l in another CLI child with its own fixture-only TZ. No old IANA formatter is executed. All inherited environment values are fixture-owned; no user environment is logged.

Run from the repository root with a newly named output directory:

```sh
python3 Scripts/Support/isolated-mri-prototype/tests/time-format-native/run.py --source output/bloque2-resume-2026-10-02/time-format-native/source-candidate-1 --formats output/env-native-tests/timezone-format-parity/formats.txt --output output/bloque2-resume-2026-10-02/time-format-native/new-run
```

The source directory must contain its pinned receipt. The runner verifies it before compilation, uses copies only, stops at first failure, and preserves every stdout/stderr plus input hashes. Plain and ASan/UBSan compare 140 formats × 3 locales × 3 zones × 3 dates, both present/NULL tm_zone, plus limited host/private-TZ mismatches. Buffers 0/1/exact/short/NULL0, immutable tm and host signatures are asserted. Basic sanitizers only; finite Mac cases, no iOS/MRI/app/device or concurrent-destroy approval.

The additional alt-month output reuses the same binaries with a three-line file `%OB`, `%Ob`, `%+`; invoke the child as `driver oracle LOCALE PRIVATE_TZ FORMATS` under TZ=PRIVATE_TZ and `driver candidate ...` under TZ=UTC0, then compare stdout bytes. Its receipt records all exact commands, outputs and executable SHA. The first historical attempt is retained as a fixture uninitialized-padding failure; the corrected driver zeros signature buffers.
