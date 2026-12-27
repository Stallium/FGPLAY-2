#!/usr/bin/env python3
"""Require image-local ENV definitions and zero libc ENV imports/exports."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess

SYMBOLS = ["_getenv", "_setenv", "_unsetenv", "_putenv", "_environ", "__NSGetEnviron"]


def verify(binary):
    outputs = {}
    for option in ("-exports", "-imports"):
        outputs[option] = subprocess.check_output(["xcrun", "dyld_info", option, str(binary)], text=True)
    outputs["symbols"] = subprocess.check_output(["xcrun", "nm", "-m", str(binary)], text=True)
    checks = {}
    for name in SYMBOLS:
        pattern = r"(?<![A-Za-z0-9_])" + re.escape(name) + r"(?=\s|$)"
        definitions = [line for line in outputs["symbols"].splitlines()
                       if re.search(pattern, line) and "(undefined)" not in line]
        checks[name] = {"defined": bool(definitions),
                        "imported": bool(re.search(pattern, outputs["-imports"])),
                        "exported": bool(re.search(pattern, outputs["-exports"])),
                        "definitions": definitions}
    result = {"binary": str(binary), "sha256": hashlib.sha256(binary.read_bytes()).hexdigest(),
              "checks": checks, "raw": outputs,
              "pass": all(x["defined"] and not x["imported"] and not x["exported"] for x in checks.values())}
    return result


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("binary", type=Path)
    p.add_argument("--receipt", type=Path, required=True)
    a = p.parse_args()
    if a.receipt.exists(): p.error("Receipt must be new")
    result = verify(a.binary.resolve())
    a.receipt.write_text(json.dumps(result, indent=2) + "\n")
    print("ENV private Mach-O boundary: " + ("PASS" if result["pass"] else "FAIL"))
    raise SystemExit(0 if result["pass"] else 1)
