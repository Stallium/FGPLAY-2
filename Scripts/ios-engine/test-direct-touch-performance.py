#!/usr/bin/env python3
"""Isolated cost check of the direct-touch layer (pokemon_input.rb).

Runs Tests/Fixtures/DirectTouchPerformance/runner.rb on technical Ruby
fixtures only: never a game, the app or a device. The candidate is always
measured; --baseline adds an interleaved A/B against another postload that
exposes the same public surface and engine_* functions.
"""
import argparse
import hashlib
import json
import os
import pathlib
import shutil
import statistics
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
ENGINE = ROOT / "ThirdParty/mkxp-z-apple-mobile"
MODES = ["idle", "windows", "message"]
METRICS = ["cpu", "wall", "allocated_objects", "gc_count", "malloc_net_delta_bytes"]


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def default_rubies():
    found = [p for p in (ROOT / ".build/ruby-validators/ruby18", ROOT / ".build/ruby-validators/ruby30")
             if p.is_file() and os.access(p, os.X_OK)]
    return found or [pathlib.Path(os.environ.get("RUBY", "/usr/bin/ruby"))]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", type=pathlib.Path)
    parser.add_argument("--candidate", type=pathlib.Path,
                        default=ENGINE / "scripts/postload/pokemon_input.rb")
    parser.add_argument("--output", type=pathlib.Path, required=True)
    parser.add_argument("--ruby", type=pathlib.Path, action="append")
    parser.add_argument("--iterations", type=int, default=100000)
    parser.add_argument("--repeats", type=int, default=3)
    args = parser.parse_args()
    if args.output.exists():
        parser.error("--output must not exist yet")
    args.output.mkdir(parents=True)
    rubies = args.ruby or default_rubies()

    inputs = {"candidate": args.candidate.resolve(),
              "fixture": ROOT / "Tests/Fixtures/DirectTouchPerformance/runner.rb",
              "harness": ENGINE / "tools/input_layer_harness.rb"}
    if args.baseline:
        inputs["baseline"] = args.baseline.resolve()
    frozen, pins = {}, []
    for name, path in inputs.items():
        copy = args.output / (name + path.suffix)
        shutil.copyfile(path, copy)
        pins.append({"name": name, "path": str(path), "sha256": sha(path)})
        frozen[name] = copy.resolve()
    receipt = {"status": "STARTED", "pins": pins, "runs": [],
               "limits": ["CPU and allocation counts concern isolated Ruby fixtures, "
                          "not the game, the engine or a device.",
                          "allocated_objects is -1 where GC.stat is unavailable (Ruby 1.8)."],
               "deviceOperations": False, "gameExecution": False}

    def save():
        (args.output / "receipt.json").write_text(json.dumps(receipt, indent=2) + "\n")

    def run(ruby, revision, mode, repeat):
        command = [str(ruby.resolve()), str(frozen["fixture"]), str(frozen[revision]), mode,
                   str(args.iterations), str(frozen["harness"])]
        result = subprocess.run(command, text=True, capture_output=True, timeout=600)
        label = f"{ruby.name}-{len(receipt['runs']):03}-{revision}-{mode}"
        (args.output / (label + ".stdout")).write_text(result.stdout)
        (args.output / (label + ".stderr")).write_text(result.stderr)
        row = {"argv": command, "revision": revision, "mode": mode, "repeat": repeat,
               "exitCode": result.returncode, "stdout": label + ".stdout",
               "stderr": label + ".stderr", "rubySHA256": sha(ruby.resolve())}
        for line in result.stdout.splitlines():
            if line.startswith("METRIC "):
                row["metrics"] = dict(piece.split("=", 1) for piece in line.split()[1:])
        receipt["runs"].append(row)
        save()
        if result.returncode != 0:
            raise SystemExit(f"FAIL {label}: {result.stdout[-400:]}{result.stderr[-400:]}")
        return row

    revisions = ["candidate"] + (["baseline"] if args.baseline else [])
    try:
        for ruby in rubies:
            run(ruby, "candidate", "semantics", 0)
            for repeat in range(args.repeats):
                order = revisions if repeat % 2 == 0 else list(reversed(revisions))
                for mode in MODES:
                    for revision in order:
                        run(ruby, revision, mode, repeat)
        summaries = []
        for ruby in rubies:
            for mode in MODES:
                item = {"ruby": str(ruby.resolve()), "mode": mode, "revisions": {}}
                for revision in revisions:
                    rows = [r["metrics"] for r in receipt["runs"]
                            if r["argv"][0] == str(ruby.resolve()) and r["revision"] == revision
                            and r["mode"] == mode]
                    values = {key: statistics.median(float(r[key]) for r in rows) for key in METRICS}
                    objects = values["allocated_objects"]
                    values["objectsPerIteration"] = objects / args.iterations if objects >= 0 else None
                    item["revisions"][revision] = values
                summaries.append(item)
                candidate = item["revisions"]["candidate"]
                print(f"{ruby.name} {mode}: cpu={candidate['cpu']:.3f}s "
                      f"objects/iteration={candidate['objectsPerIteration']}")
        receipt["summaries"] = summaries
        (args.output / "summary.json").write_text(json.dumps(summaries, indent=2) + "\n")
        receipt["sourceUnchanged"] = all(sha(pathlib.Path(p["path"])) == p["sha256"] for p in pins)
        if not receipt["sourceUnchanged"]:
            raise SystemExit("FAIL: an input changed while it was being measured")
        receipt["status"] = "PASS_ISOLATED_SEMANTICS_AND_COST"
        save()
        print(receipt["status"])
    except BaseException as error:
        receipt["status"] = "FAILED"
        receipt["error"] = repr(error)
        save()
        raise
    return 0


if __name__ == "__main__":
    sys.exit(main())
