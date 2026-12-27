# Native error dialog routing

`Scripts/ios-engine/test-error-dialog.py` extracts the exact first (iOS) definitions of `mkxp_setErrorMessage`, `mkxp_presentErrorAndWait`, `mkxp_signalErrorDismissed`, and `mkxp_setErrorMessageCallback` from a specified source file. Bodies, original full source, host and runner are preserved in each new output with SHA256 and line spans.

The harness substitutes only globals and the callback fire/set container with a mutex-protected stub. The real extracted routing executes with C++ mutex/CV/atomics and threads. No UIKit, Ruby, app, simulator or device runs. It does not test production ScopedCallback retirement or resetSessionState's full body.

Cases, each an isolated child with an external10s timeout:

- `replay`: show A with synchronous dismiss; remove listener; register B; ensure no A replay and then deliver B exactly once.
- `early`:20 synchronous callback dismissals before the actual CV wait; no sleep or artificial wake.
- `worker`: wait on the real routing with messages A then B, signal from a separate worker using a callback-delivery condition and the actual waiter mutex, join both. Early or waiting-time notification is legitimate.

Plain, ASan/UBSan and TSan use the same sources. A source with the old replay defect is checked with `--expect-old-replay`: exit1 is expected only for replay. Other errors/timeouts remain failures. Sanitizer suppression or disabled handlers are not used.

```sh
python3 Scripts/ios-engine/test-error-dialog.py --output output/new-dialog-run
python3 Scripts/ios-engine/test-error-dialog.py --source output/frozen-old/app_bridge.cpp --output output/new-old-dialog-run --expect-old-replay
```

These cases establish the narrow routing regression, not complete UI teardown or arbitrary overlapping presentation semantics. No product code is modified.
