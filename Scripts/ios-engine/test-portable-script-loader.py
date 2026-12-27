#!/usr/bin/env python3
"""Exercise the real portable-loader preload against synthetic files; no game execution."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / 'ThirdParty/mkxp-z-apple-mobile/scripts/preload/portable_script_loader.rb'
FIXTURE = ROOT / 'Tests/Fixtures/PortableScriptLoader/cases.rb'
COMMON = ['transform','updated','opened','restart','no-restart','partial','other-path','unknown','unknown-gem-function','gem-fallback','gem-precedence','gem-missing','duplicate-gate','incomplete-shape','oversized','non-ios','reload','original']
# The Mac engine has its own adapter; it adapts the same loaders.
MAC_SOURCE = ROOT / 'ThirdParty/mkxp-z/scripts/preload/portable_script_loader.rb'
MAC_CASES = '''
load ARGV[0]
fixture = File.read(ARGV[1])
loader = fixture[/^LOADER = <<'SOURCE'\\n(.*?)^SOURCE$/m, 1]
adapted = RPGMRPortableScriptLoader.adapt(loader)
raise 'OK does nothing' unless adapted.include?("Input.update; raise Reset if Input.trigger?(Input::C)\\nend")
raise 'line count changed' unless adapted.lines.to_a.size == loader.lines.to_a.size
other = loader.sub("  Input.update\\nend", "  Input.update\\n  Mouse.update\\nend")
raise 'an unknown ending was changed' if RPGMRPortableScriptLoader.adapt(other).include?('raise Reset')
puts 'PASS mac-restart ruby=' + RUBY_VERSION
helper = loader[/^def gem.*?^end$/m]
updated = helper + "\n" + fixture[/^UPDATED = <<'SOURCE'\n(.*?)^SOURCE$/m, 1]
raise 'an updated game changes its path' unless RPGMRPortableScriptLoader.contract?(updated)
adapted = RPGMRPortableScriptLoader.adapt(updated)
raise 'an updated game would not start' unless adapted.include?('if !RPGMRPortableScriptLoader.admit!(SCRIPTS)')
raise 'OK does nothing in an updated game' unless adapted.include?("\n    Input.update; raise Reset if Input.trigger?(Input::C)\n")
raise 'a loader without gem() is not this one' if RPGMRPortableScriptLoader.contract?(updated.sub(helper, ''))
puts 'PASS mac-updated ruby=' + RUBY_VERSION
'''
ADMISSION = ['admit','missing-api','missing-module','empty-module','traversal','symlink-escape','invalid-list']

def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--ruby', action='append', required=True, type=Path)
    ap.add_argument('--output', required=True, type=Path)
    args = ap.parse_args()
    args.output.mkdir(parents=True, exist_ok=False)
    source = SOURCE.read_bytes()
    frozen = args.output / 'portable_script_loader.rb'
    frozen.write_bytes(source)
    results = []
    for ruby in args.ruby:
        version = subprocess.check_output([str(ruby), '-e', 'print RUBY_VERSION'], text=True, timeout=10)
        cases = COMMON + (ADMISSION if version.startswith('3.1.') else ['legacy-no-admit'])
        syntax = subprocess.run([str(ruby), '-c', str(frozen.resolve())], capture_output=True, text=True, timeout=10)
        results.append(dict(ruby=str(ruby), version=version, case='syntax', exitCode=syntax.returncode, stdout=syntax.stdout, stderr=syntax.stderr))
        with tempfile.TemporaryDirectory(prefix='rpgmr-portable-loader-') as work:
            p = subprocess.run([str(ruby), '-e', MAC_CASES, str(MAC_SOURCE), str(FIXTURE)], cwd=work, capture_output=True, text=True, timeout=10)
        results.append(dict(ruby=str(ruby), version=version, case='mac', exitCode=p.returncode, stdout=p.stdout, stderr=p.stderr))
        print('FAIL mac ruby='+version+' '+p.stderr.strip()[:300] if p.returncode else p.stdout.strip(), flush=True)
        for case in cases:
            with tempfile.TemporaryDirectory(prefix='rpgmr-portable-loader-') as work:
                p = subprocess.run([str(ruby), str(FIXTURE), str(frozen.resolve()), case], cwd=work, capture_output=True, text=True, timeout=10)
            results.append(dict(ruby=str(ruby), version=version, case=case, exitCode=p.returncode, stdout=p.stdout, stderr=p.stderr))
            print(p.stdout.strip() or 'FAIL '+case+' ruby='+version, flush=True)
            if p.returncode:
                print(p.stderr.strip(), flush=True)
    unchanged = SOURCE.read_bytes() == source
    receipt = dict(source=str(SOURCE), sourceSHA256=hashlib.sha256(source).hexdigest(), sourceUnchanged=unchanged, fixtureSHA256=hashlib.sha256(FIXTURE.read_bytes()).hexdigest(), results=results, passed=unchanged and all(r['exitCode']==0 for r in results), limits='Synthetic contract only. No captured game code executed; no UIKit/device/gameplay proof.')
    (args.output / 'receipt.json').write_text(json.dumps(receipt, indent=2)+'\n')
    raise SystemExit(0 if receipt['passed'] else 1)

if __name__ == '__main__':
    main()
