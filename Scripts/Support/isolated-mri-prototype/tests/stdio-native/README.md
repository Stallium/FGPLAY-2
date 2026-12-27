# Prefixed session stdio — native macOS fixture

Run from repository root with a new output directory:

```sh
python3 Scripts/Support/isolated-mri-prototype/tests/stdio-native/run.py \
  --output output/bloque2-resume-2026-10-02/stdio-native-tests/NEW-DIRECTORY
```

Twelve selectors run in separate children, with a 15-second external bound,
plain, ASan/UBSan, and TSan builds. The module is copied and compiled unchanged;
its APIs remain prefixed and are not interposed. No MRI, app, simulator, game or
device is involved. Sources and hashes, commands, child logs and private files
remain in the new output directory.

Each child installs its own host fds 0–2 and checks inode, bytes, offsets, file
status and descriptor flags before/after module operations. It tests session
FILE input/output/error, logical fileno versus libc's -1 cookie fileno, fdopen
aliases, close/EBADF, freopen(path), private dup2, buffered alias flush-all that
must not flush a buffered host FILE, dup/F_DUPFD floor with a fixture-owned hole
at fd0, F_SETFL/F_GETFL, lseek, select/poll translation and POLLNVAL, 100 lifecycle
cycles, failed initialize retaining caller ownership, and fd count preservation.

For blocked read versus close/reopen, the real source is included in the same
translation unit. The fixture observes activeBorrows under the module's existing
descriptorLock; an empty pipe then keeps that admitted borrower outstanding.
There are no mocked syscalls or sleep-based assertions. A retired fd must remain
open until the old read completes, destroy must return EBUSY, and old/new reads
must reach distinct original pipe/new file bytes. The external timeout bounds
admission and join waits. Final destroy is after join and all fixture users stop.

This is a standard-stream namespace test, not an arbitrary-fd sandbox. Sanitizers
instrument the module and test code, not Darwin's precompiled libc FILE internals.
LeakSanitizer is disabled on macOS. FD counts are additional resource evidence,
not a complete heap-leak or future VM-quiescence guarantee.
