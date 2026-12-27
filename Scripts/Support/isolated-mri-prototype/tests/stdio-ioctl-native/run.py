#!/usr/bin/env python3
"""Standalone macOS test of the real image-local ioctl adapter; no MRI."""
from pathlib import Path
import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import time

HERE = Path(__file__).resolve().parent
MODULE = HERE.parents[1]
PIN = '5947e9c6dfe72cbfb92805ad894acfcd68061f4f3665ceb7dfa64837c3e2425b'
EXPORTS = ['rpgmr_session_stdio_initialize', 'rpgmr_session_stdio_stream',
           'rpgmr_session_stdio_destroy', 'fixture_ioctl_two',
           'fixture_ioctl_three', 'fixture_close']

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    out = args.output.resolve()
    if out.exists():
        raise SystemExit('Refuse existing output')
    sources = [MODULE / name for name in
               ['session-stdio.c', 'session-stdio.h', 'session-stdio-interpose.c']]
    sources += [HERE / name for name in ['caller.c', 'host.c', 'run.py']]
    before = {str(path): sha(path) for path in sources}
    if before[str(MODULE / 'session-stdio-interpose.c')] != PIN:
        raise SystemExit('Source pin differs from the assigned fix')
    frozen = out / 'frozen'
    frozen.mkdir(parents=True)
    for path in sources:
        shutil.copy2(path, frozen / path.name)
    (frozen / 'exports.txt').write_text('\n'.join('_' + name for name in EXPORTS) + '\n')
    receipt = {'status': 'running', 'scope': 'Standalone macOS native C; no MRI/app/device',
               'sourceSHA256': before, 'calls': [], 'cases': [],
               'limits': ['Only FIOCLEX/FIONCLEX noarg contract',
                          'FIONBIO/FIONREAD pointer arguments retained',
                          'Other IOC_VOID/noarg and integer argument commands require separate contracts',
                          'Sanitizers cannot generally diagnose reading an absent variadic argument',
                          'v27 cores predate this fix; no new MRI validation']}

    def call(command, tag, environment=None):
        start = time.monotonic()
        result = subprocess.run([str(x) for x in command], capture_output=True,
                                timeout=60, env=environment)
        (out / (tag + '.stdout.txt')).write_bytes(result.stdout)
        (out / (tag + '.stderr.txt')).write_bytes(result.stderr)
        receipt['calls'].append({'command': [str(x) for x in command],
                                 'exit': result.returncode,
                                 'seconds': round(time.monotonic() - start, 3),
                                 'stdout': tag + '.stdout.txt', 'stderr': tag + '.stderr.txt'})
        if result.returncode:
            raise RuntimeError(tag + ' exit=' + str(result.returncode))
        return result.stdout.decode(errors='replace'), result.stderr.decode(errors='replace')

    try:
        for variant, flags in [('plain', []), ('asan-ubsan',
                                               ['-fsanitize=address,undefined', '-fno-omit-frame-pointer'])]:
            case = out / variant
            case.mkdir()
            adapter, caller = case / 'adapter.o', case / 'caller.o'
            image, host = case / 'adapter.dylib', case / 'host'
            common = ['xcrun', 'clang', '-std=c11', '-O2', '-g', '-Wall', '-Wextra', '-Werror', *flags]
            for name, target in [('session-stdio-interpose.c', adapter), ('caller.c', caller)]:
                call(common + ['-fvisibility=hidden', '-I' + str(frozen), '-c', frozen / name,
                               '-o', target], variant + '-compile-' + name)
            call(common + ['-dynamiclib', adapter, caller,
                           '-Wl,-exported_symbols_list,' + str(frozen / 'exports.txt'),
                           '-o', image], variant + '-link')
            call(common + [frozen / 'host.c', '-o', host], variant + '-host-build')
            imports, _ = call(['nm', '-u', image], variant + '-imports')
            exports, _ = call(['nm', '-gU', image], variant + '-exports')
            caller_imports, _ = call(['nm', '-u', caller], variant + '-caller-imports')
            assert re.search(r'\b_ioctl$', caller_imports, re.M)
            assert not re.search(r'\b_ioctl$', imports, re.M), 'caller must bind the hidden image wrapper'
            assert {line.split()[-1] for line in exports.splitlines() if line.split()} == {
                '_' + name for name in EXPORTS}
            environment = {'PATH': '/usr/bin:/bin', 'LANG': 'C', 'LC_ALL': 'C'}
            if flags:
                environment.update(ASAN_OPTIONS='detect_leaks=0:halt_on_error=1',
                                   UBSAN_OPTIONS='halt_on_error=1:print_stacktrace=1')
            stdout, stderr = call([host, image], variant + '-run', environment)
            assert 'IOCTL_RESULT PASS' in stdout
            assert not re.search(r'AddressSanitizer|runtime error:', stderr)
            receipt['cases'].append({'variant': variant, 'pass': True, 'stdout': stdout,
                                     'stderr': stderr, 'adapterSHA256': sha(image),
                                     'hostSHA256': sha(host), 'callerSHA256': sha(caller),
                                     'flagsAllThreeTargets': common[2:]})
        receipt['status'] = 'pass'
    except Exception as error:
        receipt['status'] = 'fail'
        receipt['failure'] = repr(error)
    finally:
        receipt['sourcesUnchanged'] = all(sha(path) == before[str(path)] for path in sources)
        if not receipt['sourcesUnchanged']:
            receipt['status'] = 'fail'
        (out / 'receipt.json').write_text(json.dumps(receipt, indent=2) + '\n')
    print(receipt['status'], out / 'receipt.json')
    return 0 if receipt['status'] == 'pass' else 1

if __name__ == '__main__':
    raise SystemExit(main())
