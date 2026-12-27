#!/usr/bin/env python3
"""Test the actual image-local GC observer header on macOS, plain and UBSan.

Only clock calls are wrapped for deterministic failures; sleep/busy cases use
real monotonic and collecting-thread CPU clocks. No MRI/game/app is launched.
"""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[2]
HEADER = ROOT / 'Scripts/Support/isolated-mri-prototype/session-gc-observer.h'
FIXTURE = Path(__file__).with_name('fixtures') / 'gc-observer.c'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--compile-only', action='store_true')
    parser.add_argument('--run-only', action='store_true')
    args = parser.parse_args()
    assert not (args.compile_only and args.run_only)
    out = args.output.resolve()
    if not args.run_only:
        out.mkdir(parents=True, exist_ok=False)
        (out/'header.h').write_bytes(HEADER.read_bytes())
        (out/'fixture.c').write_bytes(FIXTURE.read_bytes())
        (out/'runner.py').write_bytes(Path(__file__).read_bytes())
        receipt = {'scope': 'macOS actual header only; no MRI, app, game, device',
                   'header': str(HEADER), 'headerSHA256': hashlib.sha256(HEADER.read_bytes()).hexdigest(),
                   'fixtureSHA256': hashlib.sha256(FIXTURE.read_bytes()).hexdigest(),
                   'runnerSHA256': hashlib.sha256(Path(__file__).read_bytes()).hexdigest(), 'variants': {}}
        for name, flags in [('plain', []), ('ubsan', ['-fsanitize=undefined', '-fno-sanitize-recover=all'])]:
            cmd = ['xcrun', 'clang', '-std=c11', '-O2', '-g', '-Wall', '-Wextra', '-Werror', *flags,
                   '-I', str(HEADER.parent), str(out/'fixture.c'), '-o', str(out/name)]
            run = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
            (out/(name+'-compile.stdout')).write_text(run.stdout)
            (out/(name+'-compile.stderr')).write_text(run.stderr)
            receipt['variants'][name] = {'compileArgv': cmd, 'compileExit': run.returncode}
            (out/'receipt.json').write_text(json.dumps(receipt, indent=2)+'\n')
            assert run.returncode == 0, run.stderr
            symbols = subprocess.check_output(['xcrun', 'nm', '-gU', str(out/name)], text=True, timeout=10)
            (out/(name+'-symbols.txt')).write_text(symbols)
            for symbol in ('_rpgmr_session_set_gc_observer', '_rpgmr_session_set_gc_observer_v2'):
                assert any(line.split()[-1] == symbol for line in symbols.splitlines()), symbol
            receipt['variants'][name]['exportedSetters'] = ['v1', 'v2']
            (out/'receipt.json').write_text(json.dumps(receipt, indent=2)+'\n')
    receipt = json.loads((out/'receipt.json').read_text())
    assert hashlib.sha256(HEADER.read_bytes()).hexdigest() == receipt['headerSHA256'], 'Header changed after compile'
    if not args.compile_only:
        for name in ('plain', 'ubsan'):
            cmd = [str(out/name)]
            run = subprocess.run(cmd, capture_output=True, text=True, timeout=10)
            (out/(name+'.jsonl')).write_text(run.stdout)
            (out/(name+'.stderr')).write_text(run.stderr)
            receipt['variants'][name].update({'runArgv': cmd, 'runExit': run.returncode})
            (out/'receipt.json').write_text(json.dumps(receipt, indent=2)+'\n')
            assert run.returncode == 0 and not run.stderr, (name, run.stdout, run.stderr)
            rows = [json.loads(line) for line in run.stdout.splitlines()]
            assert rows[-1]['status'] == 'PASS' and rows[-1]['cases'] == 15
            receipt['variants'][name]['cases'] = rows
        assert [r['case'] for r in receipt['variants']['plain']['cases'][:-1]] == [r['case'] for r in receipt['variants']['ubsan']['cases'][:-1]]
        receipt['status'] = 'PASS_ACTUAL_HEADER_PLAIN_AND_UBSAN'
        receipt['limits'] = 'Clock failures deterministic; live timings only establish sleep/CPU separation, not game performance.'
    else:
        receipt['status'] = 'COMPILED_NOT_RUN'
    (out/'receipt.json').write_text(json.dumps(receipt, indent=2)+'\n')
    print(json.dumps({'status': receipt['status'], 'headerSHA256': receipt['headerSHA256'], 'output': str(out)}))


if __name__ == '__main__':
    main()
