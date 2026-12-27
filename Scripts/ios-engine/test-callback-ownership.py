#!/usr/bin/env python3
"""Test the production callback header on macOS; no engine/app/game launches."""
import argparse
import datetime
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
HEADER = ROOT / "ThirdParty/mkxp-z-apple-mobile/src/bridge_callback.h"
BRIDGE = HEADER.parent / "app_bridge.cpp"
FIXTURE = ROOT / "Tests/Fixtures/NativeCallbacks/callback_ownership.cpp"
CASES = ["invalid-duplicate", "concurrent-handoff", "self-retire",
         "registry-release-reentry", "slot-release-reentry", "thirteen-slots",
         "legacy-unowned", "stress-1000"]


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def execute(argv, timeout, environment=None):
    try:
        result = subprocess.run(argv, capture_output=True, text=True,
                                timeout=timeout, env=environment)
        return {"argv": argv, "exit_code": result.returncode,
                "stdout": result.stdout, "stderr": result.stderr, "timed_out": False}
    except subprocess.TimeoutExpired as error:
        def decode(value):
            return value.decode(errors="replace") if isinstance(value, bytes) else value or ""
        return {"argv": argv, "exit_code": None, "stdout": decode(error.stdout),
                "stderr": decode(error.stderr), "timed_out": True}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--workdir", type=Path)
    parser.add_argument("--sanitizers", nargs="+", choices=["address-undefined", "thread"],
                        default=["address-undefined", "thread"])
    args = parser.parse_args()
    folder = args.workdir or Path(tempfile.mkdtemp(prefix="rpgmr-callback-ownership-"))
    folder.mkdir(parents=True, exist_ok=True)
    before = {str(path): sha(path) for path in (HEADER, FIXTURE, BRIDGE, Path(__file__).resolve())}
    slot_count = len(re.findall(r"static\s+BridgeCallback<", BRIDGE.read_text()))
    receipt = {"created_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
               "scope": "macOS header fixture only; no app, simulator or user game",
               "sources_sha256": before, "production_slots": slot_count, "runs": []}
    receipt_path = folder / "receipt.json"
    try:
        # Reserve atomically before compilation, also rejecting concurrent runners.
        with receipt_path.open("x") as stream:
            json.dump(dict(receipt, status="running"), stream, indent=2)
            stream.write("\n")
    except FileExistsError:
        parser.error("Refusing to overwrite existing receipt: " + str(receipt_path))

    def persist_logs(result, stem):
        stdout_path = folder / (stem + ".stdout.log")
        stderr_path = folder / (stem + ".stderr.log")
        stdout_path.parent.mkdir(parents=True, exist_ok=True)
        stdout_path.write_text(result["stdout"])
        stderr_path.write_text(result["stderr"])
        result["stdout_log"] = str(stdout_path.relative_to(folder))
        result["stderr_log"] = str(stderr_path.relative_to(folder))
        result["stdout_sha256"] = sha(stdout_path)
        result["stderr_sha256"] = sha(stderr_path)
    failed = slot_count != 14
    environment = dict(os.environ)
    environment.update(ASAN_OPTIONS="halt_on_error=1:abort_on_error=1",
                       UBSAN_OPTIONS="halt_on_error=1:print_stacktrace=1",
                       TSAN_OPTIONS="halt_on_error=1:abort_on_error=1")
    for sanitizer in args.sanitizers:
        executable = folder / ("callbacks-" + sanitizer)
        flags = "address,undefined" if sanitizer == "address-undefined" else "thread"
        compile_result = execute(["xcrun", "clang++", "-std=c++14", "-O1", "-g",
                                  "-Wall", "-Wextra", "-Werror", "-pthread",
                                  "-fno-omit-frame-pointer", "-fno-sanitize-recover=all",
                                  "-fsanitize=" + flags, "-I", str(HEADER.parent),
                                  str(FIXTURE), "-o", str(executable)], 30)
        persist_logs(compile_result, sanitizer + "/compile")
        entry = {"sanitizer": sanitizer, "compile": compile_result, "cases": []}
        receipt["runs"].append(entry)
        if compile_result["exit_code"] != 0:
            # Compile failures are evidence, not successful coverage.
            entry["status"] = "compile-failed"
            failed = True
            continue
        entry["executable_sha256"] = sha(executable)
        for case in CASES:
            result = execute([str(executable), case], 10, environment)
            persist_logs(result, sanitizer + "/" + case)
            result["case"] = case
            result["pass"] = result["exit_code"] == 0 and result["stdout"].strip() == "PASS " + case
            entry["cases"].append(result)
            if not result["pass"]:
                failed = True
        entry["status"] = "pass" if all(x["pass"] for x in entry["cases"]) else "failed"
        print(sanitizer + ": " + entry["status"] + " (" + str(len(entry["cases"])) + " cases)")
    receipt["sources_unchanged"] = all(sha(Path(path)) == digest for path, digest in before.items())
    failed |= not receipt["sources_unchanged"]
    receipt["pass"] = not failed
    receipt["status"] = "complete"
    receipt_path.write_text(json.dumps(receipt, indent=2) + "\n")
    print("Evidence: " + str(receipt_path.resolve()))
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
