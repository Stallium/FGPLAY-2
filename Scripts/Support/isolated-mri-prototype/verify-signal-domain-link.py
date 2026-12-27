#!/usr/bin/env python3
"""Verify the private signal-domain link boundary, not VM semantic acceptance."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess

PRIVATE = ("sigaction", "signal", "sigprocmask", "pthread_create", "pthread_join", "pthread_detach",
           "pthread_cancel", "pthread_kill", "kill", "killpg", "raise")
PUBLIC = tuple("rpgmr_session_signals_" + name for name in
               ("initialize", "enter", "leave", "disarm", "finish", "pending_workers"))


def verify(path):
    raw = {flag: subprocess.check_output(["xcrun", "dyld_info", flag, str(path)], text=True)
           for flag in ("-imports", "-exports")}
    raw["symbols"] = subprocess.check_output(["xcrun", "nm", "-m", str(path)], text=True)
    checks = {}
    for name in PRIVATE + PUBLIC:
        pattern = r"(?<![\w])_" + re.escape(name) + r"(?=\s|$|\$)"
        definitions = [line for line in raw["symbols"].splitlines()
                       if re.search(pattern, line) and "(undefined)" not in line]
        imported = bool(re.search(pattern, raw["-imports"]))
        exported = bool(re.search(pattern, raw["-exports"]))
        checks[name] = {"definitions": definitions, "imported": imported, "exported": exported,
                        "pass": len(definitions) == 1 and not imported and
                        exported == (name in PUBLIC)}
    return {"binary": str(path), "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
            "pass": all(check["pass"] for check in checks.values()), "checks": checks,
            "raw": raw, "limits": "Image-local binding only. No VM execution, private self-signal semantics, thread-join or unload acceptance implied."}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("--receipt", type=Path, required=True)
    args = parser.parse_args()
    if args.receipt.exists():
        parser.error("Receipt must be new")
    result = verify(args.binary.resolve())
    args.receipt.write_text(json.dumps(result, indent=2) + "\n")
    print("Private signal-domain link: " + ("PASS" if result["pass"] else "FAIL"))
    raise SystemExit(0 if result["pass"] else 1)
