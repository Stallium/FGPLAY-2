#!/usr/bin/env python3
"""Runs tools/test_win32_wrap_shims.rb (the iOS Win32API/DL/Fiddle shims and
INI emulation, loaded in engine order with stand-ins) on every Ruby the
engine ships: the packaged 1.8/3.1 validators when built, else host Ruby."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
TEST = ROOT / "ThirdParty/mkxp-z-apple-mobile/tools/test_win32_wrap_shims.rb"


def rubies():
    found = [p for p in (ROOT / ".build/ruby-validators/ruby18", ROOT / ".build/ruby-validators/ruby30")
             if p.is_file() and os.access(p, os.X_OK)]
    return found or [Path(os.environ.get("RUBY", "/usr/bin/ruby"))]


def main() -> int:
    failures = 0
    for ruby in rubies():
        with tempfile.TemporaryDirectory(prefix="fgplay-win32-") as work:
            result = subprocess.run([str(ruby), str(TEST), work], capture_output=True, text=True, timeout=120)
        last = (result.stdout.strip().splitlines() or [""])[-1]
        ok = result.returncode == 0 and last.startswith("PASS")
        failures += 0 if ok else 1
        print(("PASS " if ok else "FAIL ") + f"{ruby.name}: {last or result.stderr.strip()[-400:]}")
    print("win32 shims: " + ("PASS" if failures == 0 else "FAIL"))
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
