# Experimental image signal domain — technical fixtures

```sh
python3 Scripts/Support/isolated-mri-prototype/tests/signal-domain-native/run.py \
  --output output/bloque2-resume-2026-10-02/signal-domain-native/NEW-DIRECTORY
```

The real domain/actions/dispatch/mask sources form a private macOS dylib.
caller.c is a separate translation unit using ordinary libc declarations;
its calls bind to the image's hidden replacements. The CLI host is separately
linked with the real permanent broker and supplies its callbacks to the image.
No runtime source is modified, copied into a fake implementation, or mocked.

Ten plain child cases: invalid/duplicate setup and unowned API refusal; live
JOINABLE worker with publication before create returns, mask preservation,
foreign wake refusal and finish EBUSY; eight fast workers with joined TSD
retirement; bind/create failures via the explicitly supplied host callbacks;
self-longjmp outside creation; pending real VTALRM delivered when creation
restores its parent mask, proving cancellation state restored and child joined.
The current contract additionally tests real closed-pipe EPIPE with image-owned
SIGPIPE IGN; recoverable FPE/SYS delivered to a joined worker; disarm EBUSY with
a live child and successful disarm after its join; no callback for unblocked
VTALRM/PIPE/SYS after disarm; previous host SIGPIPE IGN preserved for unbound
closed-pipe writes; previous custom SIGPIPE action rejected without mutation.
No sleep-based assertions: conditions, join, and an async-safe notification
pipe establish synchronization. Each child has an external 15-second timeout.

Host-owned kernel slots are compared after broker install, after private APIs,
and after joins/dlclose. RTLD_NOLOAD must fail; a subsequent unbound VTALRM must
be consumed by the permanent broker without jumping into the retired image.
The host does not unload from lease count alone; workers are explicitly joined,
then primary owner disarms, leaves its lease, finishes, and only then dlcloses.

Fifteen compile-only objects use -Wall/-Wextra/-Werror across Mac/iPhoneOS/sim.
No iOS object is linked or run. ASan/UBSan and TSan own conflicting native
handlers, so their startup children must refuse installation without changing
slots; sanitizer handlers are never disabled. Their six lifecycle cases are
not claimed as sanitizer-covered. Image symbol/export logs show local wrappers
are hidden, not global interposers. No MRI/app/game/simulator/device is involved.

The first historical cohort targeted VTALRM/BUS/SEGV/ILL before disarm existed;
its receipt and source copies stay unchanged. The second directed regression
targets VTALRM/BUS/SEGV/ILL/FPE/PIPE/SYS with disarm, not a VM or app integration.
Only an opt-in experimental builder selects this candidate; the app and bindings
loader have not adopted it. Results must follow their frozen module identities.

New profile prerequisites and the v27/v25 static link gate can be checked without
any native compilation or image load:

```sh
python3 Scripts/Support/isolated-mri-prototype/tests/signal-domain-native/profile-link-gates.py \
  --output output/bloque2-resume-2026-10-02/signal-domain-native/NEW-GATE-DIRECTORY
```

Only four new invalid profile cases run in the three Python modes, with audit
veto of SDK/git/compiler subprocess attempts. The current verifier inspects
v27 simulator MRI18/19/31 binaries and rejects the pre-domain v25 MRI31 baseline;
independent dyld exports must contain exactly the five session lifecycle APIs.
This does not run a VM and never accesses the active v28 device build.

Permanent process-native SIGPIPE policy has a separate directed fixture:

```sh
python3 Scripts/Support/isolated-mri-prototype/tests/signal-domain-native/pipe-routing.py \
  --output output/bloque2-resume-2026-10-02/signal-domain-native/NEW-PIPE-DIRECTORY
```

It reuses the frozen real macOS domain image from disarm-pipe-contract-run-2.
Only the changed broker is compiled for the three targets; a new CLI caller
links it on macOS. A writer leased to the image blocks PIPE while main/peer
remain eligible. Two sessions exercise a leased and an unbound main recipient,
with initial DFL and prior IGN in separate children. Writes must return EPIPE,
image trap count stays zero, errno/kernel slots/FD flags stay unchanged, and
join/disarm/unload succeeds. F_GETNOSIGPIPE is read only; never set per session.

A reconstructed child using the previously frozen broker starts with unbound
eligible recipients and expects SIGPIPE termination (return -13, shell141).
Core files are disabled only in those owned CLI children. This does not alter
expectations or attribution of any historical real-MRI failure. No new native
control matrix, VM, app, game, simulator or physical device is run.
