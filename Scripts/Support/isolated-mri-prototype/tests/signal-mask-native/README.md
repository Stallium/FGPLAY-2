# Image-local sigprocmask contract

Standalone macOS arm64 C children only. No MRI, games, app, simulator or devices.

`caller.c` is an independent translation unit making an ordinary sigprocmask
call. Positive dylib links the actual hidden module; negative dylib links only
the identical caller and therefore binds libc. Host uses dlopen RTLD_LOCAL and
calls only the exported fixture entry; no global symbol interposition.

Tests GET/set=NULL, BLOCK/UNBLOCK/SETMASK, previous=NULL, native KILL/STOP
normalization, invalid how return/errno, successful errno preservation and
MAIN/worker/unrelated-host-thread masks. Worker initially differs from MAIN by
USR1; unrelated thread has its own USR2 mask. No signal is sent. Native oracle
normalizes requested masks on the worker before checking the candidate; all
owned masks restore before child exit. Negative control must keep the worker API contract correct while demonstrating
MAIN and unrelated-host contamination, not pass the positive isolation contract.

Run: python3 run.py --output NEW_PRIVATE_OUTPUT_DIRECTORY

The runner freezes exact sources and checks hashes after use. Separate plain,
ASan+UBSan and TSan child builds. Symbol/import and direct caller binding checks
apply to the plain product; sanitizers have additional runtime imports.

This proves an image-local call with a cooperating caller. It does not cover
sigprocmask hidden inside libc, siglongjmp, native signal delivery, alternate
stacks or adopting the wrapper into MRI/device builds.
