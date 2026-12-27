#!/usr/bin/env python3
"""Behaviour tests for the compatibility stubs:
nilclass_safe_stubs, pokemon_graphics_compat, http_compat and pokemon_online_stubs.

Every scenario of ThirdParty/mkxp-z-apple-mobile/tools/test_{nilclass_safe_stubs,
pokemon_graphics_compat,http_compat,pokemon_online_stubs}.rb runs in a fresh
interpreter (the scripts change core classes for good), followed by the Uranium
fixtures (Graphics-full-postload in modern and legacy mode, EliteBattle-native-
snapshot). Each runs on every Ruby found:

  RPGMR_STUB_TEST_RUBIES   os.pathsep-separated interpreters; replaces discovery.
  RPGMR_RUBY18_FIXTURE_EXECUTABLE / RPGMR_RUBY19_FIXTURE_EXECUTABLE /
  RPGMR_RUBY30_FIXTURE_EXECUTABLE, then .build/ruby-validators/ruby{18,19,30},
  then the host `ruby`.

An interpreter that cannot start is reported as SKIP; nothing is downloaded or built.
"""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
ENGINE = ROOT / "ThirdParty/mkxp-z-apple-mobile"
SUITES = [ENGINE / "tools" / name for name in (
    "test_nilclass_safe_stubs.rb",
    "test_pokemon_graphics_compat.rb",
    "test_http_compat.rb",
    "test_pokemon_online_stubs.rb",
)]
GRAPHICS = ENGINE / "scripts/postload/pokemon_graphics_compat.rb"
URANIUM = ROOT / "Tests/Fixtures/Uranium"
TIMEOUT = 120


def candidate_rubies():
    override = os.environ.get("RPGMR_STUB_TEST_RUBIES")
    if override:
        return [Path(p) for p in override.split(os.pathsep) if p]
    found = []
    for variable in ("RPGMR_RUBY18_FIXTURE_EXECUTABLE", "RPGMR_RUBY19_FIXTURE_EXECUTABLE",
                     "RPGMR_RUBY30_FIXTURE_EXECUTABLE"):
        if os.environ.get(variable):
            found.append(Path(os.environ[variable]))
    for name in ("ruby18", "ruby19", "ruby30"):
        validator = ROOT / ".build/ruby-validators" / name
        if validator.is_file() and os.access(validator, os.X_OK):
            found.append(validator)
    host = shutil.which("ruby")
    if host:
        found.append(Path(host))
    unique = []
    for path in found:
        if path not in unique:
            unique.append(path)
    return unique


def child_environment():
    env = dict(os.environ)
    # The scenarios decide these themselves.
    for name in ("RPGMR_NETWORK_POLICY", "FGPLAY_NIL_STUBS_TRACE", "MKXPZ_CERTIFIED_RUNTIME_PROFILE"):
        env.pop(name, None)
    return env


def run(ruby, arguments, work):
    return subprocess.run([str(ruby)] + [str(a) for a in arguments], cwd=work, env=child_environment(),
                          capture_output=True, text=True, timeout=TIMEOUT)


def ruby_version(ruby):
    with tempfile.TemporaryDirectory(prefix="fgplay-stubs-probe-") as work:
        try:
            result = run(ruby, ["-e", "print RUBY_VERSION"], work)
        except (OSError, subprocess.TimeoutExpired):
            return None
    return result.stdout.strip() if result.returncode == 0 and result.stdout.strip() else None


def check_one(ruby, label, arguments, expected, failures):
    with tempfile.TemporaryDirectory(prefix="fgplay-stubs-") as work:
        arguments = [a if a != "{work}" else work for a in arguments]
        try:
            result = run(ruby, arguments, work)
            output = result.stdout.strip().splitlines()
            ok = result.returncode == 0 and bool(output) and output[-1].startswith(expected)
            detail = (result.stderr.strip() or result.stdout.strip())[-600:]
        except subprocess.TimeoutExpired:
            ok, detail = False, "timeout"
    if not ok:
        failures.append(f"{label}: {detail}")
        print(f"FAIL {label}\n{detail}", flush=True)
    return ok


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--suite", action="append", default=[],
                        help="only run tool suites whose file name contains this text")
    args = parser.parse_args()
    suites = [s for s in SUITES if not args.suite or any(f in s.name for f in args.suite)]

    failures, versions, total = [], [], 0
    for ruby in candidate_rubies():
        version = ruby_version(ruby)
        if not version:
            print(f"SKIP {ruby}: interpreter did not start", flush=True)
            continue
        versions.append(version)
        passed = 0
        for suite in suites:
            listing = run(ruby, [suite, "--list"], str(ROOT))
            if listing.returncode != 0:
                failures.append(f"{suite.name} on {version}: cannot list scenarios")
                print(f"FAIL {suite.name} --list on Ruby {version}\n{listing.stderr[-600:]}", flush=True)
                continue
            for name in listing.stdout.split():
                total += 1
                if check_one(ruby, f"{suite.stem}:{name} (Ruby {version})", [suite, name, "{work}"],
                             "PASS", failures):
                    passed += 1
        if not args.suite or any(f in "pokemon_graphics_compat" for f in args.suite):
            for mode in ("modern", "legacy"):
                total += 1
                if check_one(ruby, f"Graphics-full-postload {mode} (Ruby {version})",
                             [URANIUM / "Graphics-full-postload.rb", GRAPHICS, "{work}", mode],
                             "graphics-full-postload: PASS", failures):
                    passed += 1
            total += 1
            if check_one(ruby, f"EliteBattle-native-snapshot (Ruby {version})",
                         [URANIUM / "EliteBattle-native-snapshot.rb", GRAPHICS, "{work}"],
                         "uranium-battle-snapshot-fixture: PASS", failures):
                passed += 1
        print(f"Ruby {version} ({ruby}): {passed} passed", flush=True)

    if not versions:
        print("compat stubs: FAIL (no Ruby interpreter could run)")
        return 1
    status = "PASS" if not failures else f"FAIL ({len(failures)} of {total})"
    print(f"compat stubs: {status}; Ruby {', '.join(versions)}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
