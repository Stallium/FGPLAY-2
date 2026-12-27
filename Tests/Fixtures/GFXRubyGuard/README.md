# GFX Ruby guard acquisition regression

Run `python3 Scripts/ios-engine/test-gfx-ruby-guard.py --workdir <new evidence directory> --old-header <exact archived binding-util.h>`.

The runner freezes and extracts the actual guard template, Ruby exception enum, mapping, and translation function bodies without editing them. The real local MRI registers a Ruby-facing method with no outer C++ exception guard. A Ruby `begin/ensure` caller invokes that method inside MRI `rb_protect`. Only Graphics acquisition/release and the guarded workload are deterministic seams.

Seven cases run plain and with ASan/UBSan: normal, lock native SystemExit/RuntimeError, lock Ruby raise, body native SystemExit/RuntimeError, and body Ruby raise. Failed acquisition requires body count zero and unlock count zero. Acquired operations require one unlock, preserved Ruby class/message or sentinel identity, the caller's Ruby ensure, exactly one release of copied native Exception when applicable, active GC, and successful MRI cleanup.

An exact old header runs two expected failures. If its C++ exception escapes through MRI, the host records counters and immediately exits 2; it never resumes the unwound VM or fabricates cleanup. Positive current cases require exit 0. The receipt reports expected negative results separately.

This proves the actual guard and translation using local MRI 3.4 C API. It does not execute private MRI18/19/31 ABIs, complete bindings, GL, resource disposal, an app, games, simulators, or hardware. Sanitizers instrument the fixture/helper rather than the MRI library; LeakSanitizer is disabled. Existing resource-disposal tests separately cover sealed presentation admission, recursive destruction, failed acquisition/release, and scope balance.
