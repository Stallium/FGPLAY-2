#!/usr/bin/env python3
"""Runs the behaviour tests of the engine's compatibility scripts on every
Ruby the engine ships:

  tools/test_platform_compat_sections.rb  chapter C (platform_compat.rb sections,
                                          win32_wrap.rb OEM keys), TC1-TC17
  tools/test_save_fs.rb                   save paths remapped into UserData
  tools/test_rgss_plugin_stubs.rb         chapter B (rgss_plugin_stubs.rb) with
                                          the ShellsGame fixture, TB4-TB15
  tools/test_pokemon_tilemap_fix.rb       chapter A (pokemon_tilemap_fix.rb),
                                          TA1-TA16, on the real Essentials
                                          CustomTilemap of a suite game when
                                          ~/FGplay-TestGames has one, and on a
                                          synthetic stand-in
  tools/test_pokemon_native_tilemap.rb    pokemon_native_tilemap.rb: which
                                          scripts get the native map

Rubies: the packaged validators in .build/ruby-validators (1.8 and 3.1) when
built, plus every --ruby given (e.g. a Ruby 1.9 validator); host Ruby when
there is nothing else. No game is executed.
"""
import argparse
import os
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
TOOLS = ROOT / "ThirdParty/mkxp-z-apple-mobile/tools"
SECTIONS = TOOLS / "test_platform_compat_sections.rb"
SAVES = TOOLS / "test_save_fs.rb"
STUBS = TOOLS / "test_rgss_plugin_stubs.rb"
TILEMAP = TOOLS / "test_pokemon_tilemap_fix.rb"
NATIVE_TILEMAP = TOOLS / "test_pokemon_native_tilemap.rb"

STUB_CASES = [("rgss3_full", "640x480"), ("rgss3_full", "544x416"), ("rgss3_wrapper", "640x480"),
              ("rgss2_thumbnail", "544x416"), ("rgss1_bare", "640x480"), ("conflicting_shapes", "640x480")]
TILEMAP_SCENARIOS = ["main", "no-tilemap", "mkxp-off", "empty-class", "variant"]


def rubies(extra):
    found = [p for p in (ROOT / ".build/ruby-validators/ruby18", ROOT / ".build/ruby-validators/ruby30")
             if p.is_file() and os.access(p, os.X_OK)]
    found += [Path(p) for p in extra]
    return found or [Path(os.environ.get("RUBY", "/usr/bin/ruby"))]


def run(ruby, args, env=None):
    result = subprocess.run([str(ruby)] + [str(a) for a in args], capture_output=True, text=True,
                            timeout=300, env=env)
    lines = (result.stdout + result.stderr).strip().splitlines()
    last = next((line for line in reversed(lines) if line.startswith(("PASS", "SKIP", "OK"))), "")
    ok = result.returncode == 0 and last != ""
    return ok, last if ok else "\n".join(lines[-12:])


def cases(ruby):
    """Yields (label, ok, detail) for every case on one Ruby."""
    with tempfile.TemporaryDirectory(prefix="fgplay-compat-") as work:
        work = Path(work)
        temp = work / "tmp"
        temp.mkdir()
        # Chapter C. The environment scenarios start from an empty environment.
        yield ("native tilemap",) + run(ruby, [NATIVE_TILEMAP])
        yield ("sections main",) + run(ruby, [SECTIONS, "main", work / "c-main"])
        clean = {"TMPDIR": f"{temp}/", "FGPLAY_EXPECT_TEMP": str(temp)}
        yield ("sections env-clean",) + run(ruby, [SECTIONS, "env-clean", work / "c-clean"], clean)
        kept = {"TMPDIR": str(temp), "FGPLAY_EXPECT_TEMP": str(temp), "TEMP": "/otra", "USERNAME": ""}
        yield ("sections env-preexisting",) + run(ruby, [SECTIONS, "env-preexisting", work / "c-kept"], kept)
        lost = {"TMPDIR": str(temp), "FGPLAY_EXPECT_TEMP": str(temp)}
        yield ("sections env-no-data-dir",) + run(ruby, [SECTIONS, "env-no-data-dir", work / "c-lost"], lost)
        yield ("sections plane-predefined",) + run(ruby, [SECTIONS, "plane-predefined", work / "c-plane"])
        yield ("sections game-constants",) + run(ruby, [SECTIONS, "game-constants", work / "c-constants"])
        yield ("sections game-require",) + run(ruby, [SECTIONS, "game-require", work / "c-require"])
        yield ("save paths",) + run(ruby, [SAVES])
        # Chapter B.
        for scenario, size in STUB_CASES:
            yield (f"stubs {scenario} {size}",) + run(ruby, [STUBS, scenario, size, work / f"b-{scenario}-{size}"])
        # Chapter A, on both CustomTilemap bases.
        for base in ("stock", "synthetic"):
            for scenario in TILEMAP_SCENARIOS:
                yield (f"tilemap {scenario} {base}",) + run(ruby, [TILEMAP, scenario, base])


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--ruby", action="append", default=[], help="extra Ruby interpreter to test with")
    args = parser.parse_args()
    failures = 0
    for ruby in rubies(args.ruby):
        for label, ok, detail in cases(ruby):
            failures += 0 if ok else 1
            print(("PASS " if ok else "FAIL ") + f"{ruby.name} {label}: {detail}", flush=True)
    print("compat scripts: " + ("PASS" if failures == 0 else f"FAIL ({failures})"))
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
