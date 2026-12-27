#!/usr/bin/env python3
"""Source-extracted real admission/disposal methods plus actual Disposable header."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "ThirdParty/mkxp-z-apple-mobile/src"
BRIDGE = SRC / "app_bridge.cpp"
GRAPHICS = SRC / "display/graphics.cpp"
FIXTURE = ROOT / "Tests/Fixtures/NativeCallbacks/resource_disposal.cpp"
CASES = ["closed-recursive-destructor-drain", "surface-exclusion", "exception-balance", "frame-disposal-separation"]


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def function(source, signature):
    # Preserve source bytes; mask comments/string literals solely for brace matching.
    masked = re.sub(r'//[^\n]*|/\*[\s\S]*?\*/|"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'',
                    lambda m: re.sub(r'[^\n]', ' ', m.group()), source)
    start = masked.find(signature)
    if start < 0 or masked.find(signature, start + 1) >= 0:
        raise ValueError("Missing or ambiguous source function: " + signature)
    opening = masked.index("{", start)
    depth = 0
    for index in range(opening, len(masked)):
        depth += (masked[index] == "{") - (masked[index] == "}")
        if depth == 0:
            return source[start:index + 1]
    raise ValueError("Unterminated source function: " + signature)


def execute(argv, timeout, env=None):
    try:
        p = subprocess.run(argv, text=True, capture_output=True, timeout=timeout, env=env)
        return {"argv": argv, "exit_code": p.returncode, "stdout": p.stdout, "stderr": p.stderr, "timed_out": False}
    except subprocess.TimeoutExpired as error:
        def decode(value):
            return value.decode(errors="replace") if isinstance(value, bytes) else value or ""
        return {"argv": argv, "exit_code": None, "stdout": decode(error.stdout), "stderr": decode(error.stderr), "timed_out": True}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--workdir", type=Path, required=True)
    args = parser.parse_args()
    folder = args.workdir.resolve()
    try:
        folder.mkdir(parents=True, exist_ok=False)
    except FileExistsError:
        parser.error("Refusing to reuse output folder: " + str(folder))
    inputs = [BRIDGE, GRAPHICS, SRC / "util/disposable.h", SRC / "util/intrulist.h",
              SRC / "util/exception.h", SRC / "util/sigslot/signal.hpp", FIXTURE, Path(__file__).resolve()]
    hashes = {str(p): sha(p) for p in inputs}
    frozen = folder / "frozen-sources"; frozen.mkdir()
    for path in inputs:
        shutil.copyfile(path, frozen / path.name)
    source = BRIDGE.read_text()
    names = ["s_presentationMutex", "s_presentationSuspended", "s_presentationSuspendRequested",
             "s_surfaceMutationRequested", "s_presentationDepth", "s_resourceDisposalDepth",
             "s_presentationDrainMutex", "s_presentationDrainCV", "s_presentationDrainRequested", "s_presentationDrainCompleted"]
    declarations = []
    for name in names:
        matches = re.findall(r"^static[^\n]*\b" + name + r"\b[^\n]*;", source, re.M)
        if len(matches) != 1:
            raise ValueError("Missing or ambiguous real global: " + name)
        declarations.extend(matches)
    signatures = ["bool mkxp_beginPresentation(void)", "void mkxp_endPresentation(void)",
                  "bool mkxp_isPresentationOperationActiveOnCurrentThread(void)",
                  "void mkxp_beginResourceDisposal(void)", "void mkxp_endResourceDisposal(void)",
                  "void mkxp_servicePresentationDrain(void)"]
    bridge_extracts = [function(source, signature) for signature in signatures]
    graphics_extracts = [function(GRAPHICS.read_text(), signature) for signature in
                        ["void Graphics::lockForDisposal()", "void Graphics::unlockForDisposal()"]]
    (folder / "source-extracted-admission.inc").write_text("\n\n".join(declarations + bridge_extracts) + "\n")
    (folder / "source-extracted-graphics.inc").write_text("\n\n".join(graphics_extracts) + "\n")
    receipt = {"scope": "Real source-extracted bridge/Graphics methods and Disposable header; context/surface/SharedState stubs, no MRI/GL/app",
               "sources_sha256": hashes, "extracted_signatures": signatures + ["void Graphics::lockForDisposal()", "void Graphics::unlockForDisposal()"],
               "extracted_sha256": {p.name: sha(p) for p in folder.glob("*.inc")}, "runs": [], "status": "running"}
    receipt_path = folder / "receipt.json"; receipt_path.write_text(json.dumps(receipt, indent=2) + "\n")

    def logs(result, stem):
        for stream in ["stdout", "stderr"]:
            path = folder / (stem + "." + stream + ".log"); path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(result[stream]); result[stream + "_log"] = str(path.relative_to(folder)); result[stream + "_sha256"] = sha(path)

    env = dict(os.environ); env.update(ASAN_OPTIONS="halt_on_error=1:abort_on_error=1", UBSAN_OPTIONS="halt_on_error=1", TSAN_OPTIONS="halt_on_error=1:abort_on_error=1")
    good = True
    for variant, flags in [("plain", []), ("address-undefined", ["-fsanitize=address,undefined"]), ("thread", ["-fsanitize=thread"])]:
        binary = folder / ("disposal-" + variant)
        build = execute(["xcrun", "clang++", "-std=c++14", "-O1", "-g", "-Wall", "-Wextra", "-Werror", "-pthread", "-fno-omit-frame-pointer", "-fno-sanitize-recover=all", "-DTARGET_OS_IPHONE=0", "-I", str(folder), "-I", str(SRC / "util"), "-I", str(SRC), "-I", str(SRC / "display"), str(FIXTURE), "-o", str(binary)] + flags, 30)
        logs(build, variant + "/compile")
        run = {"variant": variant, "compile": build, "cases": []}; receipt["runs"].append(run)
        if build["exit_code"] != 0:
            good = False; run["pass"] = False; continue
        run["executable_sha256"] = sha(binary)
        for case in CASES:
            result = execute([str(binary), case], 10, env); logs(result, variant + "/" + case)
            result["case"] = case; result["pass"] = result["exit_code"] == 0 and result["stdout"].strip() == "PASS " + case
            run["cases"].append(result)
        run["pass"] = all(x["pass"] for x in run["cases"]); good &= run["pass"]
        print(variant + ": " + ("PASS" if run["pass"] else "FAIL") + " (" + str(len(run["cases"])) + " cases)")
    receipt["sources_unchanged"] = all(sha(Path(p)) == digest for p, digest in hashes.items())
    receipt["pass"] = bool(good and receipt["sources_unchanged"]); receipt["status"] = "complete"
    receipt_path.write_text(json.dumps(receipt, indent=2) + "\n"); print("Evidence: " + str(receipt_path))
    return 0 if receipt["pass"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
