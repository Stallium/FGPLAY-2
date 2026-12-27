#!/usr/bin/env python3
"""Check private time/locale linkage, independently of runtime lifecycle tests."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess

NAMES = ["localtime", "localtime_r", "gmtime", "gmtime_r", "mktime", "timegm",
         "tzset", "strftime", "asctime", "asctime_r", "ctime", "ctime_r", "nl_langinfo"]
FORBIDDEN = NAMES + ["strftime_l", "tzname", "timezone", "daylight", "__darwin_altzone", "_st_get_timezone",
                     "setlocale", "uselocale"]
PUBLIC = ["rpgmr_session_time_abi", "rpgmr_session_time_ready", "rpgmr_session_time_initialize",
          "rpgmr_session_time_destroy", "rpgmr_session_time_buffer_count"]


def contains(text, name):
    return bool(re.search(r"(?<![A-Za-z0-9_])_" + re.escape(name) + r"(?=\s|\$|$)", text))


def verify(binary):
    raw = {flag: subprocess.check_output(["xcrun", "dyld_info", flag, str(binary)], text=True)
           for flag in ("-imports", "-exports")}
    raw["symbols"] = subprocess.check_output(["xcrun", "nm", "-m", str(binary)], text=True)
    checks = {}
    for name in NAMES:
        definitions = [line for line in raw["symbols"].splitlines()
                       if contains(line, name) and "(undefined)" not in line]
        checks[name] = {"defined": bool(definitions), "exported": contains(raw["-exports"], name),
                        "importedOrVariant": contains(raw["-imports"], name), "definitions": definitions}
    unexpected = [name for name in FORBIDDEN if contains(raw["-imports"], name)]
    public = {name: contains(raw["-exports"], name) for name in PUBLIC}
    iana_exports = [line for line in raw["-exports"].splitlines() if "_rpgmr_iana_" in line]
    passed = (not unexpected and not iana_exports and all(public.values()) and
              all(c["defined"] and not c["exported"] and not c["importedOrVariant"] for c in checks.values()))
    return {"binary": str(binary), "sha256": hashlib.sha256(binary.read_bytes()).hexdigest(),
            "checks": checks, "forbiddenImports": unexpected, "lifecycleExports": public,
            "ianaExports": iana_exports, "raw": raw, "pass": passed,
            "limits": "Covered image-local calls only. Explicit init after ENV/STDIO and destroy after joins before ENV/zone disposal required. No claim about host dependencies, all locale-sensitive libc APIs, physical named-zone availability or gameplay."}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("--receipt", type=Path, required=True)
    args = parser.parse_args()
    if args.receipt.exists(): parser.error("Receipt must be new")
    result = verify(args.binary.resolve())
    args.receipt.write_text(json.dumps(result, indent=2) + "\n")
    print("Private time/locale symbol boundary: " + ("PASS" if result["pass"] else "FAIL"))
    raise SystemExit(0 if result["pass"] else 1)
