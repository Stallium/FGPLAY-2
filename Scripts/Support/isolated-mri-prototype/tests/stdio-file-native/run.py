#!/usr/bin/env python3
"""Pinned standalone Darwin FILE ownership test, with an older negative control."""
from pathlib import Path
import argparse
import hashlib
import json
import re
import shutil
import subprocess
import time

HERE = Path(__file__).resolve().parent
MODULE = HERE.parents[1]
REPO = MODULE.parents[2]
PINS = {'session-stdio.c': '12ab6c2d4d758e32aebe0a727ec55824aac1c475173c178e91ef8cee471c2ad1',
        'session-stdio.h': 'bd1328e21a67ea1c3db4423fe92e52f331b395d1973b11fed34704a6072af105',
        'session-stdio-interpose.c': '076414d0868e9d60583394cffe778ff08987054247f5c0e76ceb7f9812be16e1'}
OLD_PINS = {'session-stdio.c': 'a8ef6e42dc6c95c2398286b5d12fc41fec462d6cc3c9194fa65c445edb6148cf',
            'session-stdio.h': 'b247f285a401c4466d94ecfa6a81836b21136fbe2834f6851979b52807c60c4d',
            'session-stdio-interpose.c': 'f8960301b3facc658d35b55bc41a6fdae36b524ee56a7514508e6d22601df285'}
EXPORTS = ['rpgmr_session_stdio_initialize', 'rpgmr_session_stdio_destroy',
           'fixture_open', 'fixture_fdopen', 'fixture_reopen', 'fixture_close_file',
           'fixture_flush', 'fixture_write']

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    out = args.output.resolve()
    if out.exists():
        raise SystemExit('Refuse existing output')
    older = REPO / 'output/bloque2-resume-2026-10-02/select-stdio-native/dynamic-run-1/frozen'
    before = {}
    for root, pins in [(MODULE, PINS), (older, OLD_PINS)]:
        for name, expected in pins.items():
            actual = sha(root / name)
            if actual != expected:
                raise SystemExit('Pin mismatch: ' + str(root / name))
            before[str(root / name)] = actual
    for name in ['caller.c', 'host.c', 'run.py']:
        before[str(HERE / name)] = sha(HERE / name)
    for tag, root in [('frozen', MODULE), ('negative-frozen', older)]:
        frozen = out / tag
        frozen.mkdir(parents=True)
        for name in PINS:
            shutil.copy2(root / name, frozen / name)
        for name in ['caller.c', 'host.c', 'run.py']:
            shutil.copy2(HERE / name, frozen / name)
        (frozen / 'exports.txt').write_text('\n'.join('_' + name for name in EXPORTS) + '\n')
    receipt = {'status': 'frozen', 'scope': 'Standalone macOS C native fixture; no MRI/apps/devices',
               'sourceSHA256': before, 'calls': [], 'cases': [],
               'negativeSource': str(older), 'limits': [
                   'Finite 32 flush-all/close attempts under a host-held FILE lock and condition barriers; no deterministic internal pin schedule',
                   'No guarantee for simultaneous duplicate fclose or use after fclose',
                   'Only tracked fopen/fdopen FILE paths; not all other stream creators',
                   'Dispose performed after fixture worker joins; no MRI/app validation']}
    def save():
        (out / 'receipt.json').write_text(json.dumps(receipt, indent=2) + '\n')
    save()
    print('FROZEN', out / 'receipt.json', flush=True)

    def call(command, tag, environment=None, expected=0):
        start = time.monotonic()
        result = subprocess.run([str(x) for x in command], capture_output=True,
                                timeout=60, env=environment)
        (out / (tag + '.stdout.txt')).write_bytes(result.stdout)
        (out / (tag + '.stderr.txt')).write_bytes(result.stderr)
        receipt['calls'].append({'command': [str(x) for x in command],
                                 'exit': result.returncode, 'expectedExit': expected,
                                 'seconds': round(time.monotonic() - start, 3),
                                 'stdout': tag + '.stdout.txt', 'stderr': tag + '.stderr.txt'})
        save()
        if result.returncode != expected:
            raise RuntimeError(tag + ' exit=' + str(result.returncode))
        return result.stdout.decode(errors='replace'), result.stderr.decode(errors='replace')

    try:
        for variant, flags, negative in [('negative-plain', [], True), ('plain', [], False),
                                         ('asan-ubsan', ['-fsanitize=address,undefined', '-fno-omit-frame-pointer'], False)]:
            case = out / variant
            case.mkdir()
            frozen = out / ('negative-frozen' if negative else 'frozen')
            adapter, caller, host_object = case / 'adapter.o', case / 'caller.o', case / 'host.o'
            image, host = case / 'adapter.dylib', case / 'host'
            common = ['xcrun', 'clang', '-std=c11', '-O2', '-g', '-Wall', '-Wextra', '-Werror', *flags]
            for name, target in [('session-stdio-interpose.c', adapter), ('caller.c', caller), ('host.c', host_object)]:
                call(common + ['-fvisibility=hidden', '-I' + str(frozen), '-c', frozen / name,
                               '-o', target], variant + '-compile-' + name)
            call(common + ['-dynamiclib', adapter, caller,
                           '-Wl,-exported_symbols_list,' + str(frozen / 'exports.txt'),
                           '-o', image], variant + '-link')
            call(common + [host_object, '-o', host], variant + '-host-link')
            imports, _ = call(['nm', '-u', image], variant + '-imports')
            exports, _ = call(['nm', '-gU', image], variant + '-exports')
            caller_imports, _ = call(['nm', '-u', caller], variant + '-caller-imports')
            for symbol in ['_fopen', '_fopen$DARWIN_EXTSN', '_fdopen', '_fdopen$DARWIN_EXTSN', '_fflush', '_fclose', '_freopen']:
                assert any(line.split()[-1] == symbol for line in caller_imports.splitlines() if line.split()), symbol
                if not negative:
                    assert not any(line.split()[-1] == symbol for line in imports.splitlines() if line.split()), symbol + ' must bind image-local'
            assert {line.split()[-1] for line in exports.splitlines() if line.split()} == {'_' + name for name in EXPORTS}
            environment = {'PATH': '/usr/bin:/bin', 'LANG': 'C', 'LC_ALL': 'C'}
            if flags:
                environment.update(ASAN_OPTIONS='detect_leaks=0:halt_on_error=1',
                                   UBSAN_OPTIONS='halt_on_error=1:print_stacktrace=1')
            fixture = case / 'fixtures'; fixture.mkdir()
            command = [host, image, fixture] + (['--negative'] if negative else [])
            stdout, stderr = call(command, variant + '-run', environment, expected=86 if negative else 0)
            assert ('NEGATIVE_CONTROL_REPRODUCED' if negative else 'FILE_RESULT PASS') in stdout
            assert not re.search(r'AddressSanitizer|runtime error:', stderr)
            receipt['cases'].append({'variant': variant, 'pass': True, 'negativeControl': negative,
                                     'stdout': stdout, 'stderr': stderr,
                                     'adapterSHA256': sha(image), 'hostSHA256': sha(host),
                                     'callerSHA256': sha(caller), 'flagsAllThreeTargets': common[2:]})
            save()
            print(variant, stdout.strip(), flush=True)
        receipt['status'] = 'pass'
    except Exception as error:
        receipt['status'] = 'fail'
        receipt['failure'] = repr(error)
    finally:
        receipt['sourcesUnchanged'] = all(sha(Path(path)) == expected for path, expected in before.items())
        if not receipt['sourcesUnchanged']:
            receipt['status'] = 'fail'
        save()
    print(receipt['status'], out / 'receipt.json', flush=True)
    return 0 if receipt['status'] == 'pass' else 1

if __name__ == '__main__':
    raise SystemExit(main())
