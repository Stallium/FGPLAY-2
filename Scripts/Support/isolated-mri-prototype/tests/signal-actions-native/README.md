# Private signal action storage — ARM64 Darwin fixtures

```sh
python3 Scripts/Support/isolated-mri-prototype/tests/signal-actions-native/run.py \
  --output output/bloque2-resume-2026-10-02/signal-actions-native-tests/NEW-DIRECTORY
```

Eight independent children run plain, ASan/UBSan and TSan with external 15-second
timeouts. Sources/header/fixture/oracle/runner are copied read-only and SHA256
checked before/after. No app, game, MRI, simulator or device is involved.

Cases: defaults; signals/flags/SIG_ERR validation; oldaction and exact self-alias;
KILL/STOP mask normalization without changing input; complete-tuple coherence
with three writers/three readers (240,000 operations); one-shot consumption by
exactly one of 16 receivers (160 takes total); native USR1 handler queries/changes
the table while interrupting its writer; same-thread siglongjmp from handler
followed by 1,000 successful exchanges. Callbacks use only the real lock-free
table APIs, scalar comparisons and lock-free counters (plus siglongjmp).

The module is included in the fixture translation unit only to assert its actual
16-byte atomic representation, alignment and runtime lock-free predicate. APIs
remain prefixed. Reset happens only before concurrent use. The fixture saves
all kernel dispositions and restores its temporary USR1 action before comparing
them; the table itself neither changes kernel state nor dispatches handlers.
Darwin rejects KILL/STOP kernel queries, so the preservation snapshot excludes
those two. The private API must reject their query/take/write with EINVAL,
covered separately in validation; mask normalization still strips both bits.

oracle.c compares private take reset state against Darwin sigaction queried
inside one recoverable SA_RESETHAND|SA_SIGINFO|SA_RESTART USR1 callback. Mask and
RESTART must be retained if Darwin retains them; no weakened expectation hides
a difference. It never delivers fatal default or memory faults.

Separate optimized Mac/iPhoneOS/simulator objects are examined for imports and
static atomic128 assertions. Instrumented fixtures naturally import sanitizer
runtimes; their instrumentation is not the optimized production-object proof.
The tests do not emulate SA flags, routing, mask delivery, alternate stacks,
syscall restart, callback retirement or safe image unload.

```sh
python3 Scripts/Support/isolated-mri-prototype/tests/signal-actions-native/verify-artifacts.py \
  --output output/bloque2-resume-2026-10-02/signal-actions-native-tests/NEW-ARTIFACT-DIRECTORY
```

This also freezes a libc-only control, with no table code, for plain and TSan.
The observed TSan runtime changes the default SIGUSR1 mask after restoring an
application handler (0 to 4294901503), reproduced without the module. Therefore
the two TSan handler cases retain their failing exact-kernel-preservation
assertions and are reported as a validation limit, not silently accepted. All
plain and ASan/UBSan cases and the six other TSan cases pass with the final source.
