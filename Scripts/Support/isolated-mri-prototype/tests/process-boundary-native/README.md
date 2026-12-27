# Embedded process API rejection

```sh
python3 Scripts/Support/isolated-mri-prototype/tests/process-boundary-native/run.py --source output/bloque2-resume-2026-10-02/process-boundary-native/source-candidate-1 --output output/bloque2-resume-2026-10-02/process-boundary-native/new-run
```

Only the current candidate is tested. No executable baseline fork/exec/popen and no repeated numeric syscall tests. The runner freezes verified inputs and compiles caller.c as a separate ordinary-header TU, with exact base/extended Darwin popen spellings as well. The full current stdio-link verifier must pass BEFORE any process call executes; import/definition checks prevent accidental libc fallback.

Plain and ASan/UBSan each run one owned Mac CLI child. Nine calls cover fork, execl, execle, execv, execve, ordinary/base/extended popen and pclose. Executable paths do not exist; shell commands would create a marker only in the owned child directory. All operations must reject as -1/NULL with ENOTSUP. No marker may appear; waitpid reports ECHILD after each call. All queryable signal dispositions and host0–2 FD inode/flags/offset/NOSIGPIPE stay unchanged. A fixture-owned regular FILE/FD retains its bytes and metadata after pclose rejection. No fake child is accepted as proof.

Reporter buffers bytes and writes only after all preservation checks. Valid standard argument arrays/varargs are used; source inspection confirms the wrappers have no va_start or other argument consumption. No undefined missing-sentinel test is needed. Destroy occurs after calls; FD count0..511 and NOLOAD close are cleanup evidence only.

Adapter and pure namespace module compile separately with O2/Wall/Wextra/Werror for Mac/device/simulator; the pure namespace is not linked a second time because the adapter includes it. iOS objects are not executed. Basic ASan/UBSan only, no TSan/LeakSanitizer; finite named process operations, no general process/FD sandbox guarantee. No MRI, app, simulator, physical device or games.
