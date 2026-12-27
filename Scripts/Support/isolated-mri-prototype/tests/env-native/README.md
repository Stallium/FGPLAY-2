# Native ENV module fixture

`python3 run.py --output /absolute/new/output` builds the real `../../session-environment.c` as a local macOS dylib. The host executable does not link the module: libc ENV remains an independent oracle. All writes affect disposable children, never parent state.

Plain, ASan+UBSan and TSan profiles run fourteen selectors; `--cases private-binding` selects a subset. Cached-caller.c is compiled separately with libc declarations; undefined symbols plus final dyld imports/exports are checked. Direct environ and Darwin _NSGetEnviron are covered by the original selectors. Cases require exit0, explicit PASS and actual RTLD_NOLOAD unload. Inputs frozen/pinned; existing output refused; raw logs separate from JSON; default child timeout20s.

The five snapshot selectors exercise the real `read/read_entries/read_release` API:

- `snapshot-table`: an immutable name=value table survives set/unset and a subsequent snapshot.
- `snapshot-named`: named reads return just the value, distinguish missing from an existing empty value, and survive subsequent mutations.
- `snapshot-chain`: nested reads preserve independent earlier contents; release of the head owns the entire linear chain. Ancestors are never released separately afterwards.
- `snapshot-concurrent-release`: a worker performs 1000 API mutation cycles. A condition-variable checkpoint after 500 ensures the reader observes old snapshots while the worker is still live; after the worker joins, all contents are checked again and the chain is explicitly released.
- `snapshot-concurrent-destroy`: the same workload leaves the chain outstanding so final session destruction reclaims it. No snapshot is used after destruction.

These selectors never enumerate raw `environ` during concurrency. Destruction and dlclose require worker join. `--negative-control` reconstructs a separate module only under the output folder whose `read_entries` returns the mutable table; `snapshot-table` must fail its post-mutation assertion. The reconstructed source and both hashes are recorded; the real module is untouched.

Example: `python3 run.py --output /absolute/new/output --negative-control`. For just the new selectors, pass `--cases snapshot-table snapshot-named snapshot-chain snapshot-concurrent-release snapshot-concurrent-destroy`.

Native module verification only, not Ruby ENV semantics, a Ruby GC owner, MRI allocator-zone/app/game validation or promotion. Snapshot growth and bounded memory are untested here. LeakSanitizer off explicitly on Mac: this does not establish leak freedom. ASan/UBSan/TSan diagnostics remain fatal. Never unload with live users/workers.
