#!/usr/bin/env python3
"""Actual GFXRubyGuard and exception translation, real local MRI; no app/GL/game.

Freezes current sources and optional exact old header. Old failed acquisition
must reproduce a C++ escape, while the current guard must translate to Ruby.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[2]
ENGINE = ROOT / "ThirdParty/mkxp-z-apple-mobile"
FIXTURE = ROOT / "Tests/Fixtures/GFXRubyGuard/host.cpp"
CASES = ["normal", "lock-native-system-exit", "lock-native-runtime-error",
         "lock-ruby-raise", "body-native-system-exit", "body-native-runtime-error",
         "body-ruby-raise"]


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def function(text, name):
    match = re.search(r"^(?:static VALUE|void) " + name + r"\(", text, re.M)
    if not match:
        raise ValueError("Missing actual function " + name)
    opening = text.index("{", match.start())
    depth = 0
    tokens = re.compile(r'//[^\n]*|/\*[\s\S]*?\*/|"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'|[{}]')
    for token in tokens.finditer(text, opening):
        if token.group() == "{":
            depth += 1
        elif token.group() == "}":
            depth -= 1
            if depth == 0:
                return text[match.start():token.end()]
    raise ValueError("Unclosed function " + name)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--workdir", type=Path, required=True)
    parser.add_argument("--ruby", type=Path, default=Path("/opt/homebrew/opt/ruby/bin/ruby"))
    parser.add_argument("--old-header", type=Path)
    args = parser.parse_args()
    out = args.workdir.resolve()
    out.mkdir(parents=True, exist_ok=False)
    paths = {"binding-util.h": ENGINE / "binding/binding-util.h",
             "binding-util.cpp": ENGINE / "binding/binding-util.cpp",
             "exception.h": ENGINE / "src/util/exception.h", "host.cpp": FIXTURE,
             "runner.py": Path(__file__).resolve()}
    if args.old_header:
        paths["old-binding-util.h"] = args.old_header.resolve()
    before = {str(p): sha(p) for p in paths.values()}
    frozen = out / "frozen"
    frozen.mkdir()
    for name, path in paths.items():
        shutil.copy2(path, frozen / name)
    receipt = {"status": "running", "sourcePins": before, "runs": [],
               "limits": ["Real local MRI C API and actual guard/translation bodies; Graphics acquisition is an explicit throw/ownership seam.",
                          "No GL/MRI18/19/31 ABI/full binding/app/game/hardware test.",
                          "Old C++ escape exits child immediately without resuming MRI; no fabricated cleanup.",
                          "ASan/UBSan instruments fixture/helper C++, not local MRI; LeakSanitizer disabled."]}
    def save():
        (out / "receipt.json").write_text(json.dumps(receipt, indent=2) + "\n")
    def run(command, log, expected=0, marker=None, env=None):
        p = subprocess.run(command, text=True, capture_output=True, timeout=25, env=env)
        log.parent.mkdir(parents=True, exist_ok=True)
        log.write_text(p.stdout + p.stderr)
        okay = p.returncode == expected and (marker is None or marker in log.read_text())
        receipt["runs"].append({"command": command, "log": str(log.relative_to(out)),
                                "exit": p.returncode, "expectedExit": expected,
                                "pass": okay, "logSHA256": sha(log)})
        save()
        if not okay:
            raise RuntimeError("Failed " + str(log))
        return p.stdout
    save()
    try:
        config = json.loads(run([str(args.ruby), "-rrbconfig", "-rjson", "-e",
                                  'puts JSON.generate(RbConfig::CONFIG.slice("rubyhdrdir","rubyarchhdrdir","libdir","LIBRUBYARG_SHARED","RUBY_PROGRAM_VERSION"))'], out / "ruby-info.log"))
        receipt["rubyConfig"] = config
        receipt["rubyExecutableSHA256"] = sha(args.ruby.resolve())
        source = (frozen / "binding-util.cpp").read_text()
        mapping = re.search(r"const RbException excToRbExc\[\]\s*=\s*\{[\s\S]*?\};", source).group()
        translation = mapping + "\n" + "\n".join(function(source, n) for n in
            ["nativeExceptionMessage", "releaseNativeException", "raiseRbExc"]) + "\n"
        variants = [("plain", []), ("asan-ubsan", ["-fsanitize=address,undefined"])]
        if args.old_header:
            variants.append(("old-red", []))
        for variant, flags in variants:
            folder = out / variant
            folder.mkdir()
            header = (frozen / ("old-binding-util.h" if variant == "old-red" else "binding-util.h")).read_text()
            start = header.index("template <typename Body>\nstruct GFXRubyGuardContext")
            end = header.index("#define GFX_RUBY_GUARD", start)
            (folder / "gfx-ruby-guard.inc").write_text(header[start:end])
            (folder / "rb-exception-enum.inc").write_text(re.search(r"enum RbException\s*\{[\s\S]*?\};", header).group() + "\n")
            (folder / "translation.inc").write_text(translation)
            receipt.setdefault("generatedPins", {}).update({str(p.relative_to(out)): sha(p) for p in folder.glob("*.inc")})
            binary = folder / "host"
            run(["xcrun", "clang++", "-std=c++17", "-O1", "-g", "-Wall", "-Wextra", "-Werror",
                 "-fno-omit-frame-pointer", *flags, "-I" + str(folder), "-I" + str(frozen),
                 "-isystem", config["rubyhdrdir"], "-isystem", config["rubyarchhdrdir"],
                 str(frozen / "host.cpp"), "-L" + config["libdir"], config["LIBRUBYARG_SHARED"],
                 "-Wl,-rpath," + config["libdir"], "-o", str(binary)], folder / "compile.log")
            receipt.setdefault("binaryPins", {})[str(binary)] = sha(binary)
            env = dict(os.environ, ASAN_OPTIONS="detect_leaks=0:abort_on_error=1", UBSAN_OPTIONS="halt_on_error=1")
            for case in (CASES[1:3] if variant == "old-red" else CASES):
                red = variant == "old-red"
                run([str(binary), case], folder / (case + ".log"),
                    2 if red else 0, "FAIL CXX_ESCAPED_MRI" if red else "PASS " + case, env)
        receipt["status"] = "pass"
    except Exception as error:
        receipt.update(status="failed", error=str(error))
    finally:
        receipt["inputsUnchanged"] = all(sha(Path(p)) == digest for p, digest in before.items())
        save()
    if receipt["status"] != "pass":
        raise SystemExit(receipt.get("error", "failed"))
    print(json.dumps({"status": "pass", "currentCases": len(CASES) * 2,
                      "oldExpectedFailures": 2 if args.old_header else 0,
                      "receipt": str(out / "receipt.json")}))


if __name__ == "__main__":
    main()
