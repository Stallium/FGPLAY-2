# TIME artifact verification only

```sh
python3 Scripts/Support/isolated-mri-prototype/tests/time-build-verification/run.py --output output/bloque2-resume-2026-10-02/private-time-build-verification/new-link-run
python3 Scripts/Support/isolated-mri-prototype/tests/bindings-guards/run.py --cases private-time-abi --skip-host-control --skip-historical-control --output output/bloque2-resume-2026-10-02/private-time-build-verification/new-guard-run
```

The first runner requires the exact pinned v31sim/v32device build receipts and native DLL hashes. It freezes the current verifier and build receipts, invokes only verify-time-link.py (dyld_info/nm) on the six real libraries, and expects rejection of real pre-TIME v29MRI18 by host-time imports. No library is loaded. Inputs are SHA-checked after inspection. Existing full15/18 build gate suites are not repeated.

The second selector makes nine synthetic privateTimeLocaleABI=1 receipts (MRI18/19/31 × normal/-O/PYTHONOPTIMIZE=1). It verifies rejection before output creation, input preservation and zero tool subprocess attempts, with a CPython audit veto as fail-safe. These core files are fake pinned text, not real native artifacts or usable snapshots. No compilation/admission/runtime proof.
