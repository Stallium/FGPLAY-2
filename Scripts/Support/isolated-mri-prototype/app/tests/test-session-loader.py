#!/usr/bin/env python3
"""Compile the staged real image loader on macOS with synthetic C++ ABI images."""
import argparse
import datetime
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess

HERE = Path(__file__).resolve().parent
CASES = ["preflight-switch-unused-failure", "begin-pin-release", "metadata-host-copy",
         "launcher-quarantine", "begun-failure-quarantine"]


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def invoke(argv, timeout, env=None):
    try:
        p = subprocess.run(argv, capture_output=True, text=True, timeout=timeout, env=env)
        return {"argv": argv, "exit_code": p.returncode, "stdout": p.stdout,
                "stderr": p.stderr, "timed_out": False}
    except subprocess.TimeoutExpired as error:
        def decode(value):
            return value.decode(errors="replace") if isinstance(value, bytes) else value or ""
        return {"argv": argv, "exit_code": None, "stdout": decode(error.stdout),
                "stderr": decode(error.stderr), "timed_out": True}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--prototype-root", type=Path, required=True)
    parser.add_argument("--workdir", type=Path, required=True)
    args = parser.parse_args()
    prototype = args.prototype_root.resolve()
    image = prototype / "Sources/IOSSessionPrototype/session-image.cpp"
    engine = prototype / "ThirdParty/mkxp-z-apple-mobile/src"
    main_source = engine / "main.cpp"
    inputs = [image, main_source, engine / "binding.h", engine / "app_bridge.h",
              HERE / "loader-state-host.cpp", HERE / "loader-image-fixture.cpp", Path(__file__).resolve()]
    for path in inputs:
        if not path.is_file():
            parser.error("Missing input: " + str(path))
    output = args.workdir.resolve()
    try:
        output.mkdir(parents=True, exist_ok=False)
    except FileExistsError:
        parser.error("Refusing to reuse output folder: " + str(output))
    hashes = {str(path): sha(path) for path in inputs}
    frozen = output / "frozen-sources"
    frozen.mkdir()
    for path in inputs:
        shutil.copyfile(path, frozen / path.name)

    # These checks are code inspection of main.cpp, not compiled execution of SDL.
    text = main_source.read_text()
    fatal_sequences = re.findall(r"rpgmrQuarantineLauncher\(\);\s*completeEngineHostTeardown\(host\);\s*return preserveIOSApplicationAfterEngineExit\([01]\);", text)
    review = {"fatal_paths_quarantine_before_completion_count": len(fatal_sequences),
              "begin_returns_binding_directly": "auto binding = rpgmrBeginSessionImage();" in text,
              "worker_failure_calls_quarantine": bool(re.search(r"mkxp_rgssThreadShutdownAfterFailure\(void \*userdata\)\s*\{\s*rpgmrQuarantineSessionAfterNativeFailure\(\);", text))}
    receipt = {"created_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
               "scope": "Real staged session-image.cpp, macOS loader fixtures; no MRI, SDL, app, simulator or game",
               "source_sha256": hashes, "source_inspection": review, "runs": [], "status": "running"}
    receipt_path = output / "receipt.json"
    receipt_path.write_text(json.dumps(receipt, indent=2) + "\n")

    def persist(result, stem):
        for stream in ["stdout", "stderr"]:
            path = output / (stem + "." + stream + ".log")
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(result[stream])
            result[stream + "_log"] = str(path.relative_to(output))
            result[stream + "_sha256"] = sha(path)

    env = dict(os.environ)
    env.update(ASAN_OPTIONS="halt_on_error=1:abort_on_error=1",
               UBSAN_OPTIONS="halt_on_error=1:print_stacktrace=1")
    good = len(fatal_sequences) == 4 and all(review.values())
    for variant in ["plain", "address-undefined"]:
        folder = output / variant
        folder.mkdir()
        extra = [] if variant == "plain" else ["-fsanitize=address,undefined", "-fno-sanitize-recover=all"]
        flags = ["xcrun", "clang++", "-std=c++14", "-O1", "-g", "-Wall", "-Wextra", "-Werror",
                 "-fno-omit-frame-pointer", "-DMKXPZ_BUILD_XCODE=1", "-I", str(engine)] + extra
        run = {"variant": variant, "builds": [], "cases": [], "images": []}
        receipt["runs"].append(run)
        for version in [18, 19, 31]:
            name = "RPGMRRuby" + str(version)
            path = folder / "Frameworks" / (name + ".framework") / name
            path.parent.mkdir(parents=True)
            result = invoke(flags + ["-dynamiclib", "-undefined", "dynamic_lookup",
                                      "-DFIXTURE_VERSION=" + str(version),
                                      str(HERE / "loader-image-fixture.cpp"), "-o", str(path)], 30)
            persist(result, variant + "/build-image-" + str(version))
            run["builds"].append(result)
            if result["exit_code"] == 0:
                run["images"].append({"version": version, "path": str(path), "sha256_before": sha(path)})
        host = folder / "loader-host"
        result = invoke(flags + ["-pthread", "-Wl,-export_dynamic", str(image),
                                  str(HERE / "loader-state-host.cpp"), "-o", str(host)], 30)
        persist(result, variant + "/build-host")
        run["builds"].append(result)
        if not all(x["exit_code"] == 0 for x in run["builds"]):
            run["pass"] = False
            good = False
            continue
        run["host_sha256"] = sha(host)
        for case in CASES:
            result = invoke([str(host), case], 10, env)
            persist(result, variant + "/" + case)
            result["case"] = case
            result["pass"] = result["exit_code"] == 0 and "PASS " + case in result["stdout"]
            run["cases"].append(result)
        for artifact in run["images"]:
            artifact["sha256_after"] = sha(Path(artifact["path"]))
        run["pass"] = all(x["pass"] for x in run["cases"]) and all(x["sha256_before"] == x["sha256_after"] for x in run["images"])
        good &= run["pass"]
        print(variant + ": " + ("PASS" if run["pass"] else "FAIL") + " (" + str(len(run["cases"])) + " cases)")
    receipt["sources_unchanged"] = all(sha(Path(path)) == digest for path, digest in hashes.items())
    receipt["pass"] = bool(good and receipt["sources_unchanged"])
    receipt["status"] = "complete"
    receipt_path.write_text(json.dumps(receipt, indent=2) + "\n")
    print("Evidence: " + str(receipt_path))
    return 0 if receipt["pass"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
