#!/usr/bin/env python3
"""Check the image-local sigprocmask boundary; not full signal isolation."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess


def verify(path):
    raw = {flag: subprocess.check_output(["xcrun", "dyld_info", flag, str(path)], text=True)
           for flag in ("-imports", "-exports")}
    raw["symbols"] = subprocess.check_output(["xcrun", "nm", "-m", str(path)], text=True)
    name = "_sigprocmask"
    pattern = re.escape(name) + r"(?=\s|$|\$)"
    definitions = [line for line in raw["symbols"].splitlines()
                   if re.search(pattern, line) and "(undefined)" not in line]
    imported = bool(re.search(pattern, raw["-imports"]))
    exported = bool(re.search(pattern, raw["-exports"]))
    return {"binary": str(path), "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
            "pass": len(definitions) == 1 and not imported and not exported,
            "definitions": definitions, "imported": imported, "exported": exported, "raw": raw,
            "limits": "Direct calls bound to this image only. Does not interpose inside system dylibs or isolate signal dispositions/delivery."}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("--receipt", type=Path, required=True)
    args = parser.parse_args()
    if args.receipt.exists():
        parser.error("Receipt must be new")
    result = verify(args.binary.resolve())
    args.receipt.write_text(json.dumps(result, indent=2) + "\n")
    print("Worker-local signal mask boundary: " + ("PASS" if result["pass"] else "FAIL"))
    raise SystemExit(0 if result["pass"] else 1)
