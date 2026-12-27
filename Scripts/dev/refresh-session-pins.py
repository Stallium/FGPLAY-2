#!/usr/bin/env python3
"""Keeps session-app.patch and source-fingerprints.json in step with the sources.

The iOS session build (Scripts/ios-engine/build-session-app.py) copies the repo,
checks that every pinned file still has its reviewed "before" SHA-256, applies
Scripts/Support/isolated-mri-prototype/app/session-app.patch with --fuzz=0 and
checks the "after" SHA-256. Editing a pinned file therefore breaks the build
until both files are refreshed.

  refresh   (default) For each pinned file whose content changed, re-apply that
            file's hunks to the new content (offsets and small fuzz allowed),
            regenerate its diff with zero fuzz and update both hashes.
  --fold F  Apply F's hunks to the repository file itself and stop pinning it,
            so the repository source becomes the shipped source.
  --check   Only report which pins are stale; exit 1 when any is.
"""
import argparse
import hashlib
import json
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile

REPO = pathlib.Path(__file__).resolve().parents[2]
APP = REPO / "Scripts/Support/isolated-mri-prototype/app"
PATCH = APP / "session-app.patch"
PINS = APP / "source-fingerprints.json"


def sha(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def split_patch(text: str) -> dict:
    """Returns {relative path: diff text} in patch order."""
    sections = {}
    parts = re.split(r"(?m)^(?=--- a/)", text)
    for part in parts:
        if not part.startswith("--- a/"):
            if part.strip():
                raise SystemExit("Unexpected text before the first file header in the patch")
            continue
        name = part.split("\n", 1)[0][len("--- a/"):].strip()
        sections[name] = part
    return sections


def apply_hunks(diff: str, source: pathlib.Path, fuzz: int) -> bytes:
    """Applies one file's diff to a copy of source and returns the result."""
    with tempfile.TemporaryDirectory() as work:
        work_path = pathlib.Path(work)
        target = work_path / "file"
        shutil.copy2(source, target)
        body = diff.split("\n", 2)[2]  # drop the ---/+++ headers
        patch_text = "--- a/file\n+++ b/file\n" + body
        result = subprocess.run(
            ["/usr/bin/patch", "--batch", f"--fuzz={fuzz}", "-p1", "--no-backup-if-mismatch",
             "-r", "-", "-i", "-"],
            cwd=work, input=patch_text.encode(), capture_output=True)
        if result.returncode != 0:
            raise RuntimeError(result.stdout.decode() + result.stderr.decode())
        return target.read_bytes()


def unified_diff(name: str, before: pathlib.Path, after_bytes: bytes) -> str:
    with tempfile.TemporaryDirectory() as work:
        after = pathlib.Path(work) / "after"
        after.write_bytes(after_bytes)
        result = subprocess.run(
            ["/usr/bin/diff", "-u", "--label", f"a/{name}", "--label", f"b/{name}",
             str(before), str(after)], capture_output=True)
        if result.returncode not in (0, 1):
            raise RuntimeError(result.stderr.decode())
        return result.stdout.decode()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--fold", action="append", default=[], metavar="FILE")
    parser.add_argument("--fuzz", type=int, default=2)
    args = parser.parse_args()

    pins = json.loads(PINS.read_text())
    sections = split_patch(PATCH.read_text())
    if set(sections) != set(pins):
        raise SystemExit("session-app.patch and source-fingerprints.json list different files")

    stale = [name for name, values in pins.items() if sha(REPO / name) != values["before"]]
    if args.check:
        for name in stale:
            print("STALE", name)
        return 1 if stale else 0

    for name in args.fold:
        if name not in pins:
            raise SystemExit(f"Not pinned: {name}")
        patched = apply_hunks(sections[name], REPO / name, args.fuzz)
        (REPO / name).write_bytes(patched)
        del pins[name]
        del sections[name]
        print("FOLDED", name)

    for name in list(pins):
        if sha(REPO / name) == pins[name]["before"]:
            continue
        patched = apply_hunks(sections[name], REPO / name, args.fuzz)
        diff = unified_diff(name, REPO / name, patched)
        if not diff:
            raise SystemExit(f"{name}: the patch no longer changes anything; fold or drop it")
        sections[name] = diff
        pins[name] = {"before": sha(REPO / name), "after": hashlib.sha256(patched).hexdigest()}
        print("REFRESHED", name)

    PATCH.write_text("".join(sections[name] for name in pins))
    PINS.write_text(json.dumps(pins, indent=2) + "\n")

    # Prove the result applies exactly like prepare.py does.
    with tempfile.TemporaryDirectory() as work:
        root = pathlib.Path(work)
        for name in pins:
            (root / name).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(REPO / name, root / name)
        subprocess.run(["/usr/bin/patch", "--batch", "--fuzz=0", "-p1", "-i", str(PATCH)],
                       cwd=root, check=True, capture_output=True)
        for name, values in pins.items():
            if sha(root / name) != values["after"]:
                raise SystemExit(f"Verification failed for {name}")
    print("OK", len(pins), "pinned files")
    return 0


if __name__ == "__main__":
    sys.exit(main())
