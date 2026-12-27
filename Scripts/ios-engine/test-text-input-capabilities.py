#!/usr/bin/env python3
"""Unmodified Ruby adapter + deterministic window/Input doubles; no game/device/build.

Uses existing local interpreters only. Optional RPGMR_RUBY18_FIXTURE_EXECUTABLE,
RPGMR_RUBY19_FIXTURE_EXECUTABLE and RPGMR_RUBY31_FIXTURE_EXECUTABLE add exact
legacy/supported runtimes; unavailable versions are reported, never downloaded.
"""
import argparse
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "ThirdParty/mkxp-z-apple-mobile/scripts/postload/text_input_compat.rb"
FIXTURE = ROOT / "Tests/Fixtures/TextInputCapability/cases.rb"
CASES = ("no-class", "legacy", "modern", "owners", "inactive", "dispose-error", "partial")
KEY_SOURCE = ROOT / "ThirdParty/mkxp-z-apple-mobile/scripts/preload/mkxp_wrap.rb"
KEY_FIXTURE = ROOT / "Tests/Fixtures/TextInputKeyContract/cases.rb"
KEY_CASES = ("no-input", "no-constants", "late", "closing-first", "reload", "native",
             "unknown", "partial", "mac", "android", "non-joiplay", "numeric-scope")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ruby", action="append", type=Path,
                        help="Existing interpreter; repeat for multiple versions")
    args = parser.parse_args()
    before = SOURCE.read_bytes()
    key_before = KEY_SOURCE.read_bytes()
    candidates = [str(p) for p in args.ruby] if args.ruby else [shutil.which("ruby")]
    brew = Path("/opt/homebrew/opt/ruby/bin/ruby")
    if not args.ruby and brew.is_file():
        candidates.append(str(brew))
    for suffix, prefix in (("18", "1.8."), ("19", "1.9."), ("31", "3.1.")):
        path = os.environ.get("RPGMR_RUBY" + suffix + "_FIXTURE_EXECUTABLE")
        if path:
            version = subprocess.check_output([path, "-e", "print RUBY_VERSION"],
                                              text=True, timeout=10)
            if not version.startswith(prefix):
                parser.error("Wrong version for RPGMR_RUBY" + suffix + "_FIXTURE_EXECUTABLE")
            candidates.append(path)
    interpreters = list(dict.fromkeys(str(Path(p).resolve()) for p in candidates if p))
    if not interpreters:
        parser.error("No local Ruby interpreter available")
    versions = []
    failures = []
    # Freeze only test inputs in a temporary directory; original script stays untouched.
    with tempfile.TemporaryDirectory(prefix="rpgmr-text-input-fixture-") as temporary:
        folder = Path(temporary)
        adapter = folder / "text_input_compat.rb"
        fixture = folder / "cases.rb"
        key_adapter = folder / "mkxp_wrap.rb"
        key_fixture = folder / "key-cases.rb"
        adapter.write_bytes(before)
        fixture.write_bytes(FIXTURE.read_bytes())
        key_adapter.write_bytes(key_before)
        key_fixture.write_bytes(KEY_FIXTURE.read_bytes())
        for ruby in interpreters:
            version = subprocess.check_output([ruby, "-e", "print RUBY_VERSION"],
                                              text=True, timeout=10)
            versions.append(version)
            for case in CASES:
                result = subprocess.run([ruby, str(fixture), str(adapter), case],
                                        capture_output=True, text=True, timeout=10)
                print(result.stdout.rstrip() or "FAIL " + case + " ruby=" + version,
                      flush=True)
                if result.returncode:
                    print(result.stderr.rstrip(), flush=True)
                    failures.append((version, case, result.returncode))
            for case in KEY_CASES:
                result = subprocess.run([ruby, str(key_fixture), str(key_adapter), case],
                                        capture_output=True, text=True, timeout=10)
                print(result.stdout.rstrip() or "FAIL key-contract/" + case + " ruby=" + version,
                      flush=True)
                if result.returncode or result.stderr:
                    print(result.stderr.rstrip(), flush=True)
                    failures.append((version, "key-contract/" + case, result.returncode))
    if SOURCE.read_bytes() != before:
        raise RuntimeError("Production adapter changed during fixture run; results need refresh")
    if KEY_SOURCE.read_bytes() != key_before:
        raise RuntimeError("Production key contract changed during fixture run; results need refresh")
    print("sourceSHA256=" + hashlib.sha256(before).hexdigest(), flush=True)
    print("keyContractSHA256=" + hashlib.sha256(key_before).hexdigest(), flush=True)
    for prefix in ("1.8.", "1.9.", "3.1."):
        if not any(v.startswith(prefix) for v in versions):
            print("SKIP actual Ruby " + prefix.rstrip(".") + ": no matching local interpreter supplied.",
                  flush=True)
    if failures:
        raise SystemExit("FAIL cases=" + repr(failures))
    print("Text-input capability fixtures PASS; doubles prove adapter behavior, not UIKit delivery.")


if __name__ == "__main__":
    main()
