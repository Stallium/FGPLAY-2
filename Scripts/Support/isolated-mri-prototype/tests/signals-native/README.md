# Permanent experimental signal broker — native children

Run from repository root, with a new output directory:

```sh
python3 Scripts/Support/isolated-mri-prototype/tests/signals-native/run.py \
  --output output/bloque2-resume-2026-10-02/signals-native-tests/NEW-DIRECTORY
```

The runner freezes the real C/header and fixture, builds plain, ASan/UBSan and
TSan, and runs independent macOS CLI children under15-second external bounds.
Twelve plain selectors test startup gates, existing handlers/timer rejection,
stable installation, tokens/self/worker wake routing, EBUSY until leases retire,
pthread TLS destructor on join,100 session cycles, longjmp from raise and self
wake, explicit recoverable BUS/SEGV/ILL raises, and changed ownership rejection.

Sanitizers stay enabled. Their subset tests preinstall/error and install policy;
if slots are already nondefault, install must reject without overwriting them.
No sanitizer handler is reset/disabled to make signal-delivery cases pass.
Successful compatible install is recorded only if sigaction reports defaults.
Precompiled runtime handlers and libc internals are outside sanitizer visibility.

Callbacks perform only compile-time guaranteed lock-free unsigned atomic updates;
the longjmp selector also uses siglongjmp to a sigsetjmp saved on that same thread.
No broker API, allocation, logger or mutex is called from callbacks. Worker
admission and exit use mutex/condition synchronization; hit observation uses
atomics and sched_yield with external timeout, never sleep-based assertions.

FD totals and TLS-key availability are sampled. One permanent key at installation
is intentional; repeated sessions must not allocate further keys. The contract
still requires joined workers, mapped callback code/context and all other gates;
lease count alone is not complete VM/unload quiescence. External uncoordinated
sigaction writes are not made atomic by the broker's startup checks.

No MRI, simulator, app, game or physical device. Fatal default testing is omitted
to avoid crash UI/core reports; only explicit signals with a recovering bound
callback are raised, not memory faults. Optional --module-root selects an
already frozen source directory and --modes plain --cases CASE isolates a
regression without editing the module. All failures and raw logs are preserved.
