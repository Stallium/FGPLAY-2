# Binding admission guards with synthetic receipts

```sh
python3 Scripts/Support/isolated-mri-prototype/tests/bindings-guards/run.py \
  --output output/bloque2-resume-2026-10-02/bindings-guards/NEW-DIRECTORY
```

Each selector runs the **unmodified frozen builder**, in its own Python child,
with synthetic MRI18/19/31 receipts under normal Python, `python -O`, and
`PYTHONOPTIMIZE=1`. A failed guard must leave both framework output directories
absent, preserve inputs, and make no subprocess/tool invocation. Each child
has an external 15-second timeout. Core/archive/object fixtures are text bytes
with their own SHA, not real native artifacts or a usable app snapshot.

ABI selectors: private stdio, a core built with OpenSSL, missing ENV isolation, private
worker signal masks, private signal domain, private time/locale. Also platform, core/ENV/extension SHA mismatches,
incomplete status/version/schema, and original-input preservation. A final
missing-host case uses otherwise admissible receipts to reach the last guard
before output creation. `--cases worker-signal-abi` runs a focused supplement.
For a new isolated ABI guard without rerunning host/historical controls:
`--cases private-signal-domain-abi --skip-host-control --skip-historical-control`.

An audit hook only vetoes any attempted subprocess. It does not bypass/change
receipt validation or builder source, and would make the case fail if a future
bug reaches SDK/git/compiler work. No native compilation is authorized here.

If the earlier frozen builder from the CPUID test exists, its exact old assert
is extracted into an isolated program for the three Python modes. That control
demonstrates why optimized Python bypassed it, without executing the old builder
or its output-creation side effects. The new require function must reject all
modes. This suite does not demonstrate successful admission, linking or runtime.

Focused private-time guard only: `--cases private-time-abi --skip-host-control --skip-historical-control`. This adds nine synthetic rejections (three dialects × three Python modes) without repeating previous selectors.
