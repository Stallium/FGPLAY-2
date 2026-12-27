#!/usr/bin/env python3
"""Check exact indexed blobs (or a revision) before publishing source to GitHub.

This is a focused guard against accidental artifacts and recognizable credentials,
not a complete secret/provenance audit. Run separately for each submodule too.
"""
import argparse
from pathlib import Path, PurePosixPath
import re
import subprocess
import sys


def git(repo, *args):
    return subprocess.check_output(["git", "-C", str(repo), *args])


def inspect(repo, revision=None):
    entries = git(repo, "ls-tree", "-r", "-z", revision) if revision else git(repo, "ls-files", "--stage", "-z")
    failures = []
    checked = 0
    forbidden_parts = {"output", "__pycache__", "xcuserdata", ".build", "deriveddata", "buildartifacts", "importedgames", "gamedata"}
    forbidden_suffixes = {".pyc", ".pyo", ".xcuserstate", ".mobileprovision", ".p12", ".pfx", ".ipa", ".apk", ".dmg", ".exe", ".rxdata", ".rvdata", ".rvdata2"}
    patterns = {
        "private key": rb"-----BEGIN (?:RSA |EC |OPENSSH |DSA |ENCRYPTED )?PRIVATE KEY-----",
        "GitHub token": rb"\b(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{60,})\b",
        "OpenAI key": rb"\bsk-(?:proj-|svcacct-)[A-Za-z0-9_-]{30,}\b",
        "AWS access key": rb"\b(?:AKIA|ASIA)[A-Z0-9]{16}\b",
    }
    for entry in filter(None, entries.split(b"\0")):
        metadata, raw_name = entry.split(b"\t", 1)
        parts = metadata.decode().split()
        mode, oid = (parts[0], parts[2]) if revision else (parts[0], parts[1])
        name = raw_name.decode("utf-8", "surrogateescape")
        path = PurePosixPath(name)
        if not revision and parts[2] != "0":
            failures.append((name, "unresolved merge entry"))
            continue
        if mode == "160000":
            continue  # The parent records a gitlink; inspect that repository separately.
        checked += 1
        if any(p.lower() in forbidden_parts for p in path.parts) or path.suffix.lower() in forbidden_suffixes:
            failures.append((name, "private or generated artifact"))
        if path.name == ".env" or (path.name.startswith(".env.") and path.name != ".env.example"):
            failures.append((name, "local environment file"))
        size = int(git(repo, "cat-file", "-s", oid))
        if size > 50 * 1024 * 1024:
            failures.append((name, "blob exceeds 50 MiB source budget"))
            continue
        data = git(repo, "cat-file", "blob", oid)
        for label, pattern in patterns.items():
            if re.search(pattern, data):
                failures.append((name, label))
    return checked, failures


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--revision", help="Inspect this committed revision instead of the index")
    args = parser.parse_args()
    checked, failures = inspect(args.repo, args.revision)
    for name, reason in failures:
        print(f"FAIL {name}: {reason}", file=sys.stderr)
    print(f"{'FAIL' if failures else 'PASS'}: {checked} blobs checked; {len(failures)} findings")
    return bool(failures)


if __name__ == "__main__":
    sys.exit(main())
