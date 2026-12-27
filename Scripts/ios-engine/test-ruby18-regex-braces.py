#!/usr/bin/env python3
"""Ruby 1.8 and a regular expression that starts with "{".

Compiles the script normaliser of both engines and checks which braces it
escapes, that it leaves texts such as "{1}/{2}" alone and that both engines
call it for Ruby 1.8 only.
"""
import argparse
import pathlib
import re
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
ENGINES = ("mkxp-z-apple-mobile", "mkxp-z")
CASES = [
    (r'@text.sub! (/{(.*?)}/, "")', r'@text.sub! (/\{(.*?)}/, "")'),
    (r'text.gsub(/{/, "[").gsub(/^{a}/i) { }', r'text.gsub(/\{/, "[").gsub(/^\{a}/i) { }'),
    (r'if text =~ /({x})|{y}|(?:{z})/', r'if text =~ /(\{x})|\{y}|(?:\{z})/'),
    (r'when /{a}/ then text.scan /{b}/', r'when /\{a}/ then text.scan /\{b}/'),
    # Already right, or something to repeat.
    (r'text[/\{(.*?)\}/]', None),
    (r'text =~ /a{2}[{]\d{3}(b){1,2}/', None),
    # Texts, comments, divisions and characters.
    (r'_INTL("{1}/{2}", a, b) + _INTL("TYPE/{1}")', None),
    (r"puts '/{1}/'", None),
    (r'# text.sub(/{a}/, "")', None),
    ('x = a / b; y = {1 => c / d}', None),
    ("x = (a / 2)\ny = {1 => 2 / 3}", None),
    ('if text[0] == ?" and a / b > {1 => 2}.size / 3', None),
    ('text =~ /unfinished {a}\n', None),
    ('"#{a}/#{b}"', None),
]
PROGRAM = '''
#include "binding/rpgmr-script-normalizer.h"
#include <iostream>
#include <iterator>
int main() {
    std::string source((std::istreambuf_iterator<char>(std::cin)), std::istreambuf_iterator<char>());
    const std::string before = source;
    const bool changed = rpgmrScriptNormalizer::escapeBracesWithNothingToRepeat(source);
    if (changed == (before == source)) return 1;
    std::cout << source;
    return 0;
}
'''

argparse.ArgumentParser(description=__doc__).parse_args()
failures = []
with tempfile.TemporaryDirectory() as work:
    for engine in ENGINES:
        folder = ROOT / "ThirdParty" / engine
        main = pathlib.Path(work) / (engine + ".cpp")
        main.write_text(PROGRAM)
        tool = main.with_suffix("")
        subprocess.run(["xcrun", "clang++", "-std=c++14", "-Wall", "-Wextra", "-Werror", "-fsanitize=address,undefined",
                        "-I", str(folder), str(main), "-o", str(tool)], check=True)
        for source, expected in CASES:
            run = subprocess.run([str(tool)], input=source.encode(), capture_output=True)
            if run.returncode or run.stdout.decode() != (expected or source):
                failures.append(f"{engine}: {source!r} became {run.stdout.decode()!r} {run.stderr.decode()[:200]}")
        binding = (folder / "binding/binding-mri.cpp").read_text()
        if not re.search(r"#if RAPI_FULL <= 187\n[^#]*escapeBracesWithNothingToRepeat\(\w+\)[^#]*#endif", binding):
            failures.append(f"{engine}: Ruby 1.8 does not get it")
for failure in failures:
    print("FAIL", failure)
if failures:
    raise SystemExit(1)
print(f"PASS ruby18-regex-braces: {len(CASES)} cases on {len(ENGINES)} engines")
