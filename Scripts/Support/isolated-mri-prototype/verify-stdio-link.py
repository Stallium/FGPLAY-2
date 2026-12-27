#!/usr/bin/env python3
"""Check the explicitly covered, image-local stdio symbols (not an I/O sandbox)."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess

NAMES = ["__stdinp", "__stdoutp", "__stderrp", "read", "write", "close", "dup", "dup2",
         "fcntl", "lseek", "select", "pselect", "poll", "fileno", "fopen", "fdopen", "freopen", "fclose", "fflush",
         "fstat", "fsync", "ftruncate", "isatty", "ioctl", "readv", "writev", "pread", "pwrite",
         "tcgetattr", "tcsetattr", "vprintf", "printf", "puts", "putchar", "getchar",
         "getchar_unlocked", "putchar_unlocked", "perror", "vscanf", "scanf",
         "select$DARWIN_EXTSN", "pselect$DARWIN_EXTSN", "fopen$DARWIN_EXTSN", "fdopen$DARWIN_EXTSN",
         "syscall", "__syscall", "open", "openat", "pipe", "socket", "accept",
         "fork", "execl", "execle", "execv", "execve", "popen", "popen$DARWIN_EXTSN", "pclose"]


def verify(binary):
    raw = {flag: subprocess.check_output(["xcrun", "dyld_info", flag, str(binary)], text=True)
           for flag in ("-imports", "-exports")}
    raw["symbols"] = subprocess.check_output(["xcrun", "nm", "-m", str(binary)], text=True)
    checks = {}
    for name in NAMES:
        symbol = "_" + name
        pattern = r"(?<![A-Za-z0-9_])" + re.escape(symbol) + r"(?=\s|$)"
        definitions = [line for line in raw["symbols"].splitlines()
                       if re.search(pattern, line) and "(undefined)" not in line]
        # A Darwin $UNIX2003/$NOCANCEL variant must not bypass the covered name.
        imported = bool(re.search(pattern, raw["-imports"]) or
                        re.search(re.escape(symbol) + r"\$\S+", raw["-imports"]))
        checks[symbol] = {"defined": bool(definitions), "importedOrVariant": imported,
                          "exported": bool(re.search(pattern, raw["-exports"])), "definitions": definitions}
    return {"binary": str(binary), "sha256": hashlib.sha256(binary.read_bytes()).hexdigest(),
            "checks": checks, "raw": raw,
            "pass": all(v["defined"] and not v["importedOrVariant"] and not v["exported"] for v in checks.values()),
            "limits": "Covered names only. Raw numeric syscall/__syscall deliberately return ENOTSUP. Does not prove private behaviour of unlisted APIs (including other FILE creators), inline FILE access, or dependencies that remain in other images."}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("--receipt", type=Path, required=True)
    args = parser.parse_args()
    if args.receipt.exists(): parser.error("Receipt must be new")
    result = verify(args.binary.resolve())
    args.receipt.write_text(json.dumps(result, indent=2) + "\n")
    print("Private standard-stream symbol boundary: " + ("PASS" if result["pass"] else "FAIL"))
    raise SystemExit(0 if result["pass"] else 1)
