# Native image worker join registry

Run: `python3 Scripts/Support/isolated-mri-prototype/tests/signal-worker-join-native/run.py --output NEW-DIRECTORY`.

The runner pins root's final domain C/header, freezes the real module plus tests, compiles 15 Werror objects for macOS/iPhoneOS/simulator, and runs six disposable native Mac children per mode (15-second timeout, stop first failure). No simulator/MRI/app/game/device.

Plain uses the REAL permanent broker, with no signal delivery. ASan/UBSan uses the REAL domain/actions/dispatch/mask sources with an explicit HOST TLS lease vtable instead of broker install; sanitizer signal handlers remain enabled and unchanged. This seam does not test broker dispatch under sanitizers. LeakSanitizer is disabled, so memory leak absence is not claimed. FD count, TLS keys, native joins, kernel slots, owner mask/cancelstate/errno, and RTLD_NOLOAD are separately asserted.

The six cases are returned worker without join; blocked HOST TLS destructor after child lease removal; successful sentinel join with unopposed selfjoin EDEADLK and caller context; foreign host join ENOTSUP; failed bind with native TLS completion before create returns plus EAGAIN without any child; and finish refusing an active lease-free-but-pending domain. The last refusal does NOT isolate the redundant pending branch after disarm, which is legally unreachable. Concurrent duplicate join EINVAL is not a positive asserted case; the preserved first-run fixture race exposed that ordering, then a destructor barrier removed it.

No host pthread_join is used to retire image-created workers. Host joins only foreign fixture supervisors/joiner/foreign threads. Client/TLS sentinel pointers are synthetic; TLS destructor code/key/context are HOST-owned and remain mapped. The wrapper caller is an ordinary pthread.h TU linked separately into the private dylib. Link proofs require create/join hidden definitions and no create/join exports or imports.

See EXPECTATIONS.md for the original pre-implementation proposal; its callback-join-vtable question was superseded by final root contract: ABI1 unchanged, domain resolves nativeJoin from libSystem, and pending_workers is exported. The executable tests are host.c, caller.c and run.py. No runtime source edits.
