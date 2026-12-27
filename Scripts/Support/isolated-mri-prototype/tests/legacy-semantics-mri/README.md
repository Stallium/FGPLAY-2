# Directed private MRI18 legacy semantics

One pure MRI18 process evaluates the 32-assertion fixture without stdlib, game, app or physical device. The host uses the real session-runtime.cpp and permanent signal broker, and reuses the existing boundary harness forwarding shim and C API/init helpers. It initializes private ENV/STDIO/time/signals/dynamic-loader before Ruby, verifies cleanup completion and quiescence, retires the actual runtime controller, checks descriptor closure, and unloads the image once. No host-global restoration or VM retry.

The runner checks the caller-confirmed build receipt SHA, all frozen core-input hashes, actual MRI18 source hashes and dylib hash, and cached-source/Makefile/archive hashes before and after. It freezes fixture and host/controller/shim bytes in a new evidence directory. Any failed assertion stops this cohort; logs and failed receipt remain intact.

```sh
python3 Scripts/Support/isolated-mri-prototype/tests/legacy-semantics-mri/run.py \
  --build-receipt /private/tmp/rpgmr-core53-simulator-20261004/receipt.json \
  --build-receipt-sha256 7d4b7a35931f3d6f43e7f81155f26c62f82f4b22d8d45605fc9317cbcbb31d4c \
  --output output/redesign-2026-10-04/legacy-semantics/NEW-COHORT \
  --execute-confirmed
```

Run only with root authorization and exclusive coordination of simulator F4AA533F-B05E-4326-B1FC-37AEBF751939. It must start Shutdown; the runner shuts down only a simulator it booted. Other booted simulators remain untouched. Compile and execute commands have bounded timeouts.

Passing requires exact private Ruby stdout `PASS legacy_class_semantics checks=32`, zero protected-evaluation state, the fixture's positive warning-capture check and no Object#id warning, an additional once-only private-stderr warning control, cleanup complete/pending0, and successful real controller retirement/unload. This proves directed semantics and lifecycle with the pinned simulator core, not gameplay, device execution or broad compatibility.

Executed evidence: `output/redesign-2026-10-04/legacy-semantics/run-2/receipt.json` passes all 32 assertions and lifecycle gates using core SHA `db1aac76d4a864b83f25a78db66465ca5dc5800963f13d4aa64aa3feaa5c5694`. All 95 pinned input/source/cache files stayed unchanged. The owned simulator was shut down afterward. `run-1` remains as a failed compilation receipt: a frozen tzcode file named `version` shadowed libc++ `<version>` through `-I`; the runner now uses `-iquote` for its own headers. No Ruby or simulator ran in run-1. The two constant-reinitialization warnings in run-2 are expected Ruby 1.8.1 replacement diagnostics; Object#id emits none.
