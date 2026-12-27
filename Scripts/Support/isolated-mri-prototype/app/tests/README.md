# Staged image-loader tests

The runner compiles the **real** staged `Sources/IOSSessionPrototype/session-image.cpp`
and its staged `binding.h` / `app_bridge.h` on macOS. Three synthetic C++ dylibs
are placed under `Frameworks/RPGMRRuby{18,19,31}.framework`. They implement only
the image ABI and emit load, unload, dispose and vtable invocation counters to
the permanent host. They contain no MRI, SDL, engine binding or user game.

```sh
python3 Scripts/Support/isolated-mri-prototype/app/tests/test-session-loader.py \
  --prototype-root /absolute/path/to/staged-prototype \
  --workdir /absolute/path/to/new-evidence-directory
```

The output directory must be new. Each build has a 30-second timeout; each case
uses its own disposable process with a 10-second timeout. The five cases run
both normally and with ASan/UBSan:

- Preflight 18 → 19 and unused-worker failure: unload without calling dispose,
  retaining eligibility for another Begin.
- Begin 19: atomic returned vtable remains version 19, metadata/binding 31 is
  denied, release calls dispose exactly once, and both independent RTLD_NOLOAD
  and dyld queries confirm actual unload. Double Begin/release are rejected.
- Host-owned metadata CString remains valid after the image unload until the
  next getter on the same thread. Caller-owned string copies remain valid
  across subsequent getters.
- Launcher quarantine closes admission even if host teardown is subsequently
  marked complete; no image is loaded by rejected metadata/Begin requests.
- Begun-worker failure retains its uncertain image without dispose/unload and
  rejects Begin, metadata and release. Retention is the required safe outcome
  in this case, not reported as a successful unload.

The runner records frozen source copies, source and executable hashes, raw
stdout/stderr in separate files, commands, counters and case outcomes. It also
checks the four terminal `main.cpp` paths place launcher quarantine before
completion, worker failure calls its quarantine hook, and Begin returns the
binding directly. Those main.cpp checks are source inspection; they do not
compile or execute its SDL lifecycle.

This validates the loader state machine with the real implementation. It does
not validate MRI cleanup, runtime workers/TLS, ENV ownership, resource budgets,
Swift/MainActor callbacks, RGSS, SDL/ANGLE/audio, app admission or physical
devices. Real MRI and whole-app receipts remain separate evidence.


## Process-state ownership baseline (actual session-scope.h)

```sh
python3 Scripts/Support/isolated-mri-prototype/app/tests/test-session-scope.py \
  --workdir /absolute/path/to/new-evidence-directory
```

The runner includes the **actual app/session-scope.h** in disposable macOS C++
processes, without MRI, EngineHost, games, apps, devices, simulators or UI. It
freezes inputs, checks hashes before/after, records builds, binary hashes and
separate raw logs, and refuses an existing output directory. Builds are bounded
to 30 seconds and cases to 10 seconds. Nine cases run plain and ASan/UBSan;
closing a captured stdout backup runs plain only and expects SIGABRT (-6).

These assert **current negative behavior**, not acceptance of fixed ownership:
host ENV replacement/creation/deletion lost, host signal handler overwritten,
host stdout sink replaced with the snapshot target, and late cwd baseline.
The early-cwd case is a positive boundary control. Host writes occur in a
separate thread after snapshot, joined before restore; no uncontrolled libc
race is fabricated. Stdio uses C freopen/FD1, not Ruby IO. Cwd models initialization
ordering with real chdir, not an integrated EngineHost execution.

Closed stdin/stdout/stderr/all demonstrate an additional constructor alias:
open(".") and dup reuse the closed standard descriptor; restore temporarily
points it at a directory and the destructor recloses it. They do **not** abort.
The restore-abort case identifies the captured stdout duplicate using fstat,
closes it, and observes the actual abort with no private-member access or syscall
mock. Full findings and limitations are in
output/bloque2-resume-2026-10-02/isolation-policy-review.md.


## Host-directory boundary tests (actual header)

```sh
python3 Scripts/Support/isolated-mri-prototype/app/tests/test-host-directory.py \
  --workdir /absolute/path/to/new-evidence-directory \
  --patched-main output/bloque2-resume-2026-10-02/host-directory/main.cpp.patched
```

Sixteen selectors run plain and ASan/UBSan in separate disposable macOS
children. They cover early/double capture, separate A/B scopes, renamed
host directory identity, quiescent rejection/retry, explicit restoration only,
closed standard descriptors, EBADF/ESTALE without abort, process-local FD
exhaustion, and preserving an FD reused by a foreign owner before destruction.
A real session-scope late-capture case remains an explicitly negative boundary
control; no EngineHost/game is executed. The patched main check inspects lexical
call order only, including RGSS+image quiescence gate and quarantine.

The optional frozen-header control selects the two destructor reuse cases with
`--expect-old-destructor`; expected loss is recorded as historical negative
behavior. Default mode requires the foreign FD to survive. Sequential fstat
identity checking does not prove safety against concurrent close/reuse by an
uncoordinated owner. This fixture suite is not production acceptance.


## Compiled cwd boundary methods (source-extracted)

```sh
python3 Scripts/Support/isolated-mri-prototype/app/tests/test-host-directory-boundary.py \
  --workdir /absolute/path/to/new-evidence-directory \
  --patched-main output/bloque2-resume-2026-10-02/host-directory/main.cpp.patched
```

The two real methods are extracted verbatim, pinned, and compiled with the
actual host-directory header plus explicit data-layout/lifecycle stubs. Five
cases validate resources/RGSS/VM denial, restore before callback, and no-capture
behavior in plain and ASan/UBSan. Minimal source-derived negative controls remove
only the resources conjunct or move only callback before restore; each must
exit1. The callbacks observe cwd/quarantine at entry, not only final state.
This is compiled boundary logic, not actual EngineHost/SDL/Ruby/app execution.
The fixture selects the iOS source branch using test macros; it does not run an
iOS build, real dispatcher or main queue. Output preserves exact source spans,
hashes, builds and raw logs. See host-directory/BOUNDARY_TESTS.md in the evidence.
