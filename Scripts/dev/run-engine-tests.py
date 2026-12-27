#!/usr/bin/env python3
"""Runs every Scripts/ios-engine/test-* regression script and summarises them.

Usage: Scripts/dev/run-engine-tests.py [--log-dir DIR] [--timeout SECONDS] [name-filter...]
"""
import argparse
import pathlib
import re
import subprocess
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parents[2]


def missing_private_baselines(test: pathlib.Path):
    """Baselines under output/ that a test compares against but that this
    checkout does not have (output/ is local evidence, never committed)."""
    source = test.read_text(errors="replace")
    paths = sorted(set(re.findall(r"""['"](output/[^'"]+)['"]""", source)))
    return [path for path in paths if not (ROOT / path).exists()]


def required_arguments(test: pathlib.Path, log_dir: pathlib.Path):
    """Fills the arguments every harness takes (a fresh output/work folder and
    the committed graphics.cpp as a baseline); reports the ones it cannot."""
    usage = subprocess.run(["python3", str(test), "--help"], cwd=ROOT, capture_output=True,
                           text=True, timeout=60).stdout
    required = [token for token in usage.split() if token.startswith("--")]
    usage_line = usage.split("\n\n")[0]
    extra, missing = [], []
    work = log_dir / (test.stem + "-work")
    if work.exists():
        subprocess.run(["rm", "-rf", str(work)], check=True)
    for flag in ("--output", "--workdir"):
        if f"[{flag}" not in usage_line and flag in usage_line:
            extra += [flag, str(work)]
    if "--baseline-source" in usage_line and "[--baseline-source" not in usage_line:
        # Negative control: the limiter from before the missed-frame fix.
        extra += ["--baseline-source",
                  str(ROOT / "Tests/Fixtures/FrameStallBaseline/src/display/graphics.cpp")]
    for flag in required:
        name = flag.split("=")[0].rstrip(",")
        if name in ("--help", "--output", "--workdir", "--baseline-source"):
            continue
        if f"[{name}" not in usage_line and name in usage_line and name not in missing:
            missing.append(name)
    return extra, missing


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--log-dir", type=pathlib.Path, default=pathlib.Path("/tmp/fgplay-engine-tests"))
    parser.add_argument("--timeout", type=int, default=600)
    parser.add_argument("filters", nargs="*")
    args = parser.parse_args()
    args.log_dir.mkdir(parents=True, exist_ok=True)
    tests = sorted((ROOT / "Scripts/ios-engine").glob("test-*"))
    tests = [t for t in tests if t.suffix in (".py", ".sh")]
    if args.filters:
        tests = [t for t in tests if any(f in t.name for f in args.filters)]
    failures, skipped = [], []
    for test in tests:
        baselines = missing_private_baselines(test)
        if baselines:
            # output/ holds private before/after evidence that is never committed.
            print(f"{'SKIP':12} {'':7} {test.name} (needs private baseline {', '.join(baselines)})", flush=True)
            skipped.append(test.name)
            continue
        command = ["python3", str(test)] if test.suffix == ".py" else ["bash", str(test)]
        log = args.log_dir / (test.name + ".log")
        if test.suffix == ".py":
            extra, missing = required_arguments(test, args.log_dir)
            if missing:
                print(f"{'SKIP':12} {'':7} {test.name} (needs {', '.join(missing)})", flush=True)
                skipped.append(test.name)
                continue
            command += extra
        start = time.monotonic()
        try:
            with log.open("wb") as stream:
                code = subprocess.run(command, cwd=ROOT, stdout=stream, stderr=subprocess.STDOUT,
                                      timeout=args.timeout).returncode
        except subprocess.TimeoutExpired:
            code = "timeout"
        status = "PASS" if code == 0 else f"FAIL({code})"
        print(f"{status:12} {time.monotonic() - start:6.1f}s {test.name}", flush=True)
        if code != 0:
            failures.append(test.name)
    ran = len(tests) - len(skipped)
    print(f"{ran - len(failures)}/{ran} passed, {len(skipped)} skipped; logs in {args.log_dir}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
