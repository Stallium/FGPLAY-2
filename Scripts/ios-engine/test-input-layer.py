#!/usr/bin/env python3
"""Runs the behaviour tests of the engine's input layer
(scripts/postload/pokemon_input.rb) on every Ruby the engine ships: the
packaged 1.8.7 and 3.1 validators when they are built, plus host Ruby.

Every scenario of tools/test_input_layer.rb runs in its own process (the
launch profile is read when the layer loads). Fixtures only: no game, app or
device is involved.
"""
import argparse
import os
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
TOOLS = ROOT / "ThirdParty/mkxp-z-apple-mobile/tools"
DRIVER = TOOLS / "test_input_layer.rb"
# Legacy-compatible files: run on every Ruby.
EVERY_RUBY = ["test_direct_touch_window_arbitration.rb",
              "test_direct_touch_semantic_adapters.rb",
              "test_realidea_direct_pointer.rb",
              "test_late_text_input_patch.rb"]
# Use host Ruby syntax (or only read sources): run once on host Ruby.
HOST_ONLY = ["test_direct_pointer_contract.rb", "test_mobile_text_input.rb"]


def rubies():
    found = [p for p in (ROOT / ".build/ruby-validators/ruby18", ROOT / ".build/ruby-validators/ruby30")
             if p.is_file() and os.access(p, os.X_OK)]
    host = pathlib.Path(os.environ.get("RUBY", "/usr/bin/ruby"))
    return found + [host], host


def run(ruby, arguments):
    result = subprocess.run([str(ruby)] + arguments, cwd=TOOLS, capture_output=True,
                            text=True, timeout=600)
    lines = (result.stdout.strip().splitlines() or [""])
    return result.returncode == 0 and "FAIL" not in result.stdout, lines[-1] or result.stderr.strip()[-400:]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("scenario", nargs="*", help="only these scenarios of test_input_layer.rb")
    args = parser.parse_args()
    all_rubies, host = rubies()
    failures = 0
    for ruby in all_rubies:
        listing = subprocess.run([str(ruby), str(DRIVER), "list"], capture_output=True, text=True,
                                 timeout=120)
        names = [name for name in listing.stdout.split() if not args.scenario or name in args.scenario]
        if listing.returncode != 0 or not names:
            print(f"FAIL {ruby.name}: cannot list scenarios {listing.stderr.strip()[-400:]}")
            failures += 1
            continue
        for name in names:
            ok, last = run(ruby, [str(DRIVER), name])
            failures += 0 if ok else 1
            print(("PASS " if ok else "FAIL ") + f"{ruby.name} {name}: {last}")
        if args.scenario:
            continue
        for test in EVERY_RUBY + (HOST_ONLY if ruby == host else []):
            ok, last = run(ruby, [str(TOOLS / test)])
            failures += 0 if ok else 1
            print(("PASS " if ok else "FAIL ") + f"{ruby.name} {test}: {last}")
    print("input layer: " + ("PASS" if failures == 0 else f"FAIL ({failures})"))
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
