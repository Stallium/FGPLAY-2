#!/usr/bin/env python3
"""FGplay launch flags reach the preloads and drive the asset tolerance.

Preloads run before mkxp_wrap.rb defines the MKXP module, so the flags must be
read through the native System module. This runs the real flag block of
platform_compat.rb and the real fgplay_asset_tolerance.rb under a stub engine
(System, Bitmap and Audio only) with host Ruby. No game code is executed.
"""
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
PRELOAD = ROOT / "ThirdParty/mkxp-z-apple-mobile/scripts/preload"

STUB = r"""
module System
  def self.managed_config_dir; ENV['FGPLAY_TEST_DIR']; end
end
class Bitmap
  attr_reader :size
  def initialize(*args)
    if args.length == 1 && args.first.is_a?(String)
      raise Errno::ENOENT, args.first unless File.exist?(args.first)
    end
    @size = args
  end
end
module Audio
  def self.se_play(name, *rest)
    raise Errno::ENOENT, name
  end
end
"""

CHECK = r"""
raise 'MKXP must not exist during preloads' if defined?(MKXP)
expected = ENV['FGPLAY_TEST_TOLERANT'] == '1'
raise "joiplay flag not read: #{$joiplay.inspect}" unless $joiplay == false
raise "flags not read: #{FGPLAY_LAUNCH_FLAGS.inspect}" unless FGPLAY_LAUNCH_FLAGS['tier'] == 'core'
raise 'missing audio must be skipped' unless Audio.se_play('Audio/SE/none').nil?
begin
  bitmap = Bitmap.new('Graphics/Pictures/none')
  raise 'tolerance applied without the flag' unless expected
  raise "unexpected placeholder #{bitmap.size.inspect}" unless bitmap.size == [32, 32]
rescue Errno::ENOENT
  raise 'missing picture still raised with tolerantAssets=1' if expected
end
puts "ok tolerant=#{expected}"
"""


JOIPLAY_CHECK = r"""
raise 'MKXP must not exist during preloads' if defined?(MKXP)
puts "joiplay=#{$joiplay.inspect}"
"""

# Contents of `.fgplay-launch-flags` (None: no file) -> expected `$joiplay`.
# The signal stays on unless the host writes exactly `joiplay=0`, and it is
# always a real boolean (some games test `$joiplay != nil`).
JOIPLAY_CASES = [
    (None, "true"),
    ("tier=core\n", "true"),
    ("tier=core\njoiplay=1\n", "true"),
    ("joiplay=00\n", "true"),
    ("tier=core\njoiplay=0\n", "false"),
]


# What the engine binding defines on every object, then the entry-or-identifier
# question that modern Essentials plugins ask.
OBJECT_ID_STUB = r"""
module Kernel
  def id; object_id; end
  def type; self.class; end
end
"""
OBJECT_ID_CHECK = r"""
Entry = Struct.new(:id, :type)
values = [:CUT, 'CUT', 7, nil, true, Object.new, [], {}]
asked = values.map { |value| [value.respond_to?(:id), value.respond_to?(:type)] }.uniq
found = [:CUT, Entry.new(:CUT)].map { |move| move.respond_to?(:id) ? move.id : move }
same = (values.all? { |value| value.id == value.object_id } rescue 'NoMethodError')
puts "asked=#{asked.inspect} found=#{found.map(&:class).uniq.inspect} same=#{same}"
"""
OBJECT_ID_KEPT = "asked=[[true, true]] found=[Integer, Symbol] same=true"
OBJECT_ID_GONE = "asked=[[false, false]] found=[Symbol] same=NoMethodError"
OBJECT_ID_CASES = [
    (None, OBJECT_ID_KEPT),
    ("tier=core\nobjectID=1\n", OBJECT_ID_KEPT),
    ("tier=known-profile\nobjectID=0\n", OBJECT_ID_GONE),
]


def object_id_block(source: str) -> str:
    match = re.search(r"^if RUBY_VERSION >= '1\.9'\n  if FGPLAY_LAUNCH_FLAGS\['objectID'\].*?^end$",
                      source, re.S | re.M)
    if not match:
        raise SystemExit("FAIL: Object#id block not found in platform_compat.rb")
    return match.group(0)


def check_object_id(ruby: str, source: str) -> int:
    failures = 0
    for flags, expected in OBJECT_ID_CASES:
        with tempfile.TemporaryDirectory(prefix="fgplay-objectid-") as work:
            if flags is not None:
                Path(work, ".fgplay-launch-flags").write_text(flags, encoding="utf-8")
            script = Path(work, "case.rb")
            script.write_text("\n".join([STUB, OBJECT_ID_STUB, flag_block(source), object_id_block(source),
                                         OBJECT_ID_CHECK]), encoding="utf-8")
            env = dict(os.environ, FGPLAY_TEST_DIR=work)
            result = subprocess.run([ruby, str(script)], cwd=work, env=env,
                                    capture_output=True, text=True, timeout=20)
            label = "no flag file" if flags is None else repr(flags)
            if result.returncode != 0 or result.stdout.strip() != expected:
                failures += 1
                print(f"FAIL objectID ({label}): {(result.stdout + result.stderr).strip()}")
            else:
                print(f"PASS objectID ({label}): {expected}")
    return failures


def flag_block(source: str) -> str:
    # Contract: the block runs from the managed
    # directory lookup to the line that starts with the `$joiplay` assignment,
    # and needs nothing but System.managed_config_dir.
    match = re.search(r"^FGPLAY_MANAGED_DIR = begin.*?^\$joiplay\s*=.*?$", source, re.S | re.M)
    if not match:
        raise SystemExit("FAIL: launch flag block not found in platform_compat.rb")
    return match.group(0)


def check_joiplay(ruby: str, block: str) -> int:
    failures = 0
    for flags, expected in JOIPLAY_CASES:
        with tempfile.TemporaryDirectory(prefix="fgplay-joiplay-") as work:
            if flags is not None:
                Path(work, ".fgplay-launch-flags").write_text(flags, encoding="utf-8")
            script = Path(work, "case.rb")
            script.write_text(STUB + block + "\n" + JOIPLAY_CHECK, encoding="utf-8")
            env = dict(os.environ, FGPLAY_TEST_DIR=work)
            result = subprocess.run([ruby, str(script)], cwd=work, env=env,
                                    capture_output=True, text=True, timeout=20)
            label = "no flag file" if flags is None else repr(flags)
            if result.returncode != 0 or result.stdout.strip() != f"joiplay={expected}":
                failures += 1
                print(f"FAIL joiplay ({label}): {(result.stdout + result.stderr).strip()}")
            else:
                print(f"PASS joiplay ({label}): {expected}")
    return failures


def main() -> int:
    ruby = os.environ.get("RUBY", "ruby")
    platform_compat = (PRELOAD / "platform_compat.rb").read_text(encoding="utf-8")
    tolerance = (PRELOAD / "fgplay_asset_tolerance.rb").read_text(encoding="utf-8")
    failures = check_joiplay(ruby, flag_block(platform_compat))
    failures += check_object_id(ruby, platform_compat)
    for tolerant in ("1", "0"):
        with tempfile.TemporaryDirectory(prefix="fgplay-flags-") as work:
            Path(work, ".fgplay-launch-flags").write_text(
                f"tier=core\njoiplay=0\ntolerantAssets={tolerant}\nadjustments=4\n", encoding="utf-8")
            script = Path(work, "case.rb")
            script.write_text(STUB + flag_block(platform_compat) + "\n" + tolerance + "\n" + CHECK,
                              encoding="utf-8")
            env = dict(os.environ, FGPLAY_TEST_DIR=work, FGPLAY_TEST_TOLERANT=tolerant)
            result = subprocess.run([ruby, str(script)], cwd=work, env=env,
                                    capture_output=True, text=True, timeout=20)
            output = (result.stdout + result.stderr).strip()
            if result.returncode != 0 or "ok tolerant=" not in result.stdout:
                failures += 1
                print(f"FAIL tolerantAssets={tolerant}: {output}")
            else:
                print(f"PASS tolerantAssets={tolerant}: {result.stdout.strip()}")
    print("fgplay launch flags: " + ("PASS" if failures == 0 else "FAIL"))
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
