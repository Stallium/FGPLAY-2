# Real MRI exception collector fixtures

`exception_host.cpp` includes production binding-util and exception-report headers and executes synthetic adversarial exceptions from exception_cases.rb against the actual pure MRI runtimes. No games/saves/apps.

Run from repository root with explicitly selected disposable simulator:

```sh
python3 Scripts/ios-engine/test-exception-report.py \
  --mri18-root /absolute/fresh-build-with-18 \
  --mri19-root /absolute/fresh-build-with-19 \
  --mri31-root /absolute/fresh-build-with-31 \
  --simulator EXPLICIT_OWNED_SIMULATOR_UUID \
  --output output/new-exception-report-run
```

Roots contain `rubyNN/` configured source/headers and `rubyNN-session-zone.dylib`. Output must not already exist. The caller boots/manages its own simulator; the runner does not install an app. Each runtime is a separate bounded disposable process. Assertions cover18 exception shapes/formatters, protected collect state0 and preservation of pending errinfo, including genuinely private Object formatters. Use C++14 for legacy vendor header compatibility. These tests do not certify app callsites, resource teardown/unload or arbitrary formatter execution time.

MRI18 also registers a hostile trace_var on `$!`. The test uses direct ruby_errinfo only for setup/control and wraps collect with an outer rb_protect to observe the historical escaped error without crashing. Normal mode expects state0/identity preserved/zero trace hits. For a frozen historical header, add `--versions 18 --helper-header /absolute/old-header --expect-trace-failure`; that negative must observe an external Ruby error, changed errinfo and trace hits, then successfully untrace. No $SAFE>=4 coverage is claimed.
