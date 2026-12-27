# Adversarial MRI isolation harness

Disposable native C host plus independent synthetic Ruby A/B fixtures. Never
loads user games, libraries or saves. This is an experimental validator for the
pure embedded Ruby runtime, not app/backend admission or an RGSS certification.

## Run

macOS packaged MRI reference controls (the repository is discovered by walking
parents; no user-specific path is embedded):

```sh
python3 Scripts/Support/isolated-mri-prototype/tests/run.py \
  --workdir output/isolation-controls \
  --variants ruby18 ruby19 ruby30 \
  --modes isolated-processes shared new-module
```

`ruby30` is the existing packaged build directory name; its observed dialect is
Ruby3.1.3. The negative cases deliberately return4 with30/31 leaks and late A
callbacks during B. The runner prints PASS only when that negative is observed;
an init failure, crash or timeout does not count as a useful negative control.

Pure prototype dylibs in a flat cache, named `ruby18.dylib`, `ruby19.dylib`,
`ruby31.dylib`, using an explicitly selected disposable simulator:

```sh
python3 Scripts/Support/isolated-mri-prototype/tests/run.py \
  --cache-dylibs /absolute/path/to/prototype-cache \
  --workdir output/isolation-prototype \
  --simulator EXPLICIT_SIMULATOR_UUID \
  --variants ruby18 ruby19 ruby31 \
  --modes reload-host-scope --session-cycles 20 \
  --native-worker --host-altstack --extended --no-thread-dump --timeout 15
```

`--libraries-json FILE` overrides entries with a JSON `variant: absolute dylib
path` mapping; useful for immutable candidate names. `--adapter EXECUTABLE`
accepts an existing host with `LIB MODE ROOT A B` arguments. With `--simulator`
that executable is invoked directly by simctl; do not supply another simctl
wrapper. Without an adapter, the runner builds one small C executable using
clang; no Xcode project, app, UI input or game launch occurs. Every process is
bounded (default8s, max45s for optional hold30s). Default workdir is a fresh
temporary folder; explicit workdir is recommended for persistent evidence.

Use a one-cycle smoke before20. Refuse larger tests after an unexplained native
resource failure; improve teardown rather than ignoring the resource gate.

## Contract and coverage

A patches String/Kernel/Object (instance and singleton methods), module include,
prepend if available, constants/global variables, actual and synthetic features,
load_path, full ENV mutations, cwd, stdio and SIGUSR1. It owns an at_exit callback,
finalizer and Ruby thread. Independent B checks original behavior and records
late A callbacks through host-owned phase files. B then seeds its own state;
each following A checks cleanliness. N cycles mean N clean B evaluations,
N+1 clean A evaluations and2N+1 genuine VM unloads, including final B→A.

`--extended` retains16 suspended Fiber if supported,8 compiled zlib contexts,
and 8 StringIO contexts, and checks Math. The encoding feature verifies real UTF_8, Windows_1252, Windows_31J and UTF_16LE
constants, exact bytes and three roundtrips repeated8 times (48 retained Strings).
MRI31 missing these constants fails; legacy runtimes without them report
unsupported. Default extended features now include encoding. Features
report `exercised` or `unsupported`, never treating missing extensions as tested.
`--extension-features fiber,zlib,stringio,math,encoding` can isolate a failing
feature. Ruby1.8 syntax is preserved. There is no OpenSSL feature: FGplay 2 builds
no OpenSSL (Docs/FGPLAY2_OPENSSL_IOS.md).

Teardown order: `ruby_cleanup(protect state)` → restore sigaction, sigaltstack
and pthread_sigmask → restore complete ENV/cwd/stdio in scoped mode → optional
root hook `rpgmr_dispose_native_tls` → native signal/resource gates → dlclose →
RTLD_NOLOAD and actual dyld Ruby-image count → next session. Legacy argv is
writable and fresh for each init; Init_ext is never invoked twice in1.9/3.1.

The gates require exact baseline thread count, FD count and available pthread
key capacity before unload. No unknown FD/TLS/thread is forcibly closed to make
them pass. If native thread epilogue is still visible, observe up to1s then retain
the same exact gate. Diagnostic thread dumps use public self-process APIs,
without suspending threads, and can be disabled. The optional root syntax TLS
get/set exports are exercised by a separate joined pthread before cleanup.

Signal gates check every mask bit and enabled altstack pointer/size. For a
disabled Darwin stack, restore supplies MINSIGSTKSZ because the syscall rejects
the kernel's disabled snapshot size0. A native fixture blocks SIGUSR2 to make
restoration discriminating. No fault signal is induced. Restoring AFTER Ruby
cleanup proves clean context between sessions; safe ordering INSIDE cleanup,
before freeing any registered Ruby altstack, remains a runtime responsibility.

`--native-worker` puts all sessions on a joined host pthread. Baseline during
session is main+worker; after join it must return to the prior thread/TLS count
and preserve the host main thread's own signal mask/altstack. `--host-altstack`
starts the execution thread with an enabled host-owned alternate stack, testing
exact restoration of existing registration as well as the disabled case.

`reload-raw` is a negative for ENV/cwd/stdio; handlers and signal context still
restore as mandatory safety before code removal. Do not use it with experimental
allocators that can own host ENV pointers. `--hold-seconds 0..30` is for controlled
self-process vmmap observation after all gates/unloads. The fixture-only
`RPGMR_ISOLATION_STOP_AFTER_FIRST_VM` cuts the sequence for one-vs-three map
comparisons; such diagnostic runs do not pass the full A/B acceptance contract.

## Evidence

Each run freezes C/Ruby/helper/runner sources, stores command options, adapter
hash, immutable dylib hashes before/after, stdout/stderr including redirected
fixture streams, callbacks, gates, and RSS/physical footprint/virtual/malloc
in-use/allocated metrics. `behavioral_pass` and `resource_issues` are separate.
No automatic memory budget is invented: assess actual post-cleanup deltas and
plateaus, and do not claim no leaks solely from a PASS label.

The audit receipts remain under
`output/bloque2-2026-10-02/isolation-tests`; their historical README separates
failed candidates from exact verified cohorts. Latest31 v5 cohort SHA256:
`97bd93dfae6dd0e28dbe65c8d2f30e244a83c73ff14cff0bad1f141d2e3f1b39`:
20 extended A→B→A cycles on main and native worker each completed41 genuine
unloads,32 independent B checks, clean signals/FD/thread/TLS, and zero traced GC
maps pending. Memory retained one additional1280B allocation at cycle15, then
plateaued; default malloc grew its reserved arena once on main. This does not
certify zero external/system retention or arbitrary longer runs.

Subsequent independent fresh Ruby3.1 reconstruction SHA256
`01d82445ce35cfe1597282db02ae130a27b375f7da8a78d6594ee92c0dab813f`
repeated the extended native-worker cohort with 41 real unloads and a clean main
signal peer gate. Exact receipts and metrics are in
`output/bloque2-2026-10-02/isolation-tests/fresh-v5/RESULTADOS.md`.

Earlier Ruby1.9 candidates retained 48B/three allocations per VM, and the
worker/main signal peer gate caught a changed MAIN mask after join despite a
clean worker scope. A private candidate with corrected Mach-O setjmp/longjmp
symbols and a session-owned encoding strdup callback, SHA256
`e8d5922941ae9b70a778116f571bfa2d63568627b327a1c93b6f169d589180a4`,
passed 20 extended native-worker cycles (41 unloads, 31 checks per B), retained
its main signal context and had constant malloc in-use/block count. This exact
cohort is recorded in `fresh-v5/ruby19v6-summary.json`; older failed receipts
remain preserved. The private candidate still needs its own consolidated
reproducible build receipt before promotion.

Known limits: Ruby1.8 has no Fiber/prepend; no MRI has OpenSSL. None of these candidates validates UIKit, SDL, ANGLE,
audio, C++/RGSS callbacks, user games, physical devices or persistence. Production
backend admission requires those separate checks. A successful cohort does not
prove zero external/system retention or arbitrary longer-run stability.
