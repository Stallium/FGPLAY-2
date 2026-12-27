# Scheduler Ruby 1.8: pure MRI A/B

This is an explicit experimental candidate test. It does not select an app or
default scheduler, build bindings, install an app, or load games/user data.

Run from the repository root:

```sh
python3 Scripts/Support/isolated-mri-prototype/tests/scheduler18/run.py \
  --candidate-receipt /tmp/rpgmr-isolated-mri-v19-cooperative18-sim-20261002/receipt.json \
  --baseline-receipt /tmp/rpgmr-isolated-mri-v17-env-guards-sim-20261002/receipt.json \
  --output output/bloque2-resume-2026-10-02/scheduler18-tests/NEW-DIRECTORY
```

Only the assigned technical simulator F4AA533F-B05E-4326-B1FC-37AEBF751939 is
permitted. It must be Shutdown before the test; the runner boots it exclusively
and shuts it down even on failure. Each pure MRI process has a 30-second bound.
The candidate is executed first, twice initialized/cleaned/unloaded in the same
process. A failed candidate stops the cohort before baseline execution.

The fixture requires Ruby 1.8 family and logs its exact version; current sources
declare 1.8.8. Dylib and build input identities are pinned independently to the
exact assigned build receipts. Seven cases run in each VM: two CPU-only workers
must both progress before first completion (no yields inside these loops),
explicit Thread.pass, sleep, blocking pipe reader/writer, Thread.kill with ensure,
no interpreter preemption during Thread.critical, and exception propagation via
join. These are bounded synthetic assertions, not a wall-clock fairness or game
performance benchmark.

The root-owned C host asserts its ITIMER_VIRTUAL interval and SIGVTALRM handler
before the VM, after init, after threads, and immediately after ruby_cleanup,
before helper signal restoration. The negative baseline must fail this timer
ownership assertion while every Ruby semantics, resource, signal-context and
unload assertion still passes. Its expected exit 1 is recorded separately from
the overall negative-control PASS. No failure of those other gates is waived.

Frozen sources and libraries, logs, command results and SHA256 before/after are
stored in the new output directory. All declared cached source, Makefile and
archive inputs are checked read-only against build receipt hashes; original
cores/caches remain unchanged. Sources in the output copies are sealed read-only.

The initial `cooperative-v19-vs-baseline-v17` output is preserved as a fixture
identification failure: it incorrectly demanded Ruby 1.8.7. The runner stopped
before baseline. It cannot establish thread semantics because the first guard
raised before any threading cases.
