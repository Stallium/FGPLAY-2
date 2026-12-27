#!/usr/bin/env python3
"""Builds the synthetic ShellsGame projects (Tests/Fixtures/ShellsGame) for a
run on the real engine: one RPG Maker project per scenario, each with three
scripts -- the scenario name, the fake plugin definitions (scenarios.rb) and
Main (main.rb). Main prints SHELLS_CHECK / SHELLS_RESULT lines to the engine
log. No game content is used.

Usage: make-shells-game-fixture.py --output DIR [--ruby RUBY]
"""
import argparse
import os
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
FIXTURE = ROOT / "Tests/Fixtures/ShellsGame"

# scenario -> (RGSS version, Library, scripts file)
SCENARIOS = {
    "rgss1_bare": (1, "RGSS104E.dll", "Scripts.rxdata"),
    "conflicting_shapes": (1, "RGSS104E.dll", "Scripts.rxdata"),
    "rgss2_thumbnail": (2, "RGSS202E.dll", "Scripts.rvdata"),
    "rgss3_full": (3, "System\\RGSS301.dll", "Scripts.rvdata2"),
    "rgss3_wrapper": (3, "System\\RGSS301.dll", "Scripts.rvdata2"),
}

# Marshals [[id, name, deflated source], ...] with binary strings, which every
# RGSS Ruby (1.8 included) reads back as plain strings.
PACK = r"""
require 'zlib'
output, scenario, *sources = ARGV
entries = [['ShellsScenario', "SHELLS_SCENARIO = #{scenario.inspect}\n"]]
entries << ['ShellsGame', File.open(sources[0], 'rb') { |io| io.read }]
entries << ['Main', File.open(sources[1], 'rb') { |io| io.read }]
data = entries.each_with_index.map do |(name, source), index|
  name = name.dup.force_encoding('ASCII-8BIT')
  packed = Zlib::Deflate.deflate(source).force_encoding('ASCII-8BIT')
  [index + 1, name, packed]
end
File.open(output, 'wb') { |io| io.write(Marshal.dump(data)) }
"""


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--ruby", default=os.environ.get("RUBY", "ruby"))
    args = parser.parse_args()
    for scenario, (version, library, scripts) in SCENARIOS.items():
        project = args.output / f"ShellsGame-{scenario}"
        (project / "Data").mkdir(parents=True, exist_ok=False)
        (project / "Game.ini").write_text(
            "[Game]\r\n"
            f"Library={library}\r\n"
            f"Scripts=Data\\{scripts}\r\n"
            f"Title=ShellsGame {scenario} (RGSS{version})\r\n"
            "RTP=\r\n", encoding="utf-8")
        subprocess.run([args.ruby, "-e", PACK, str(project / "Data" / scripts), scenario,
                        str(FIXTURE / "scenarios.rb"), str(FIXTURE / "main.rb")], check=True)
        print(f"{project} (RGSS{version})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
