#!/usr/bin/env python3
"""Execute one directed pure MRI18 cohort with pinned inputs and existing lifecycle."""
import argparse, importlib.util, json, platform, shutil, subprocess
from pathlib import Path

HERE = Path(__file__).resolve().parent
PROTOTYPE = HERE.parent.parent
ROOT = PROTOTYPE.parents[2]
spec = importlib.util.spec_from_file_location('stdio_common', HERE.parent / 'stdio-mri/run.py')
common = importlib.util.module_from_spec(spec)
spec.loader.exec_module(common)
sha, call, SIMULATOR = common.sha, common.call, common.SIMULATOR

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--build-receipt', type=Path, required=True)
    parser.add_argument('--build-receipt-sha256', required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--execute-confirmed', action='store_true')
    args = parser.parse_args()
    if not args.execute_confirmed:
        parser.error('Root authorization and exclusive simulator coordination required')
    bp = args.build_receipt.resolve()
    if sha(bp) != args.build_receipt_sha256:
        parser.error('Build receipt hash mismatch')
    build = json.loads(bp.read_text())
    if build.get('status') != 'built' or build.get('platform') != 'iphonesimulator':
        parser.error('Built simulator receipt required')
    for abi in ['standardStreamsABI', 'environmentIsolationABI', 'privateSignalDomainABI',
                'privateTimeLocaleABI', 'cleanupCompletionABI', 'privateDynamicLoaderABI']:
        if build.get(abi) != 1:
            parser.error('Required private ABI missing: ' + abi)
    out = args.output.resolve()
    if out.exists():
        parser.error('Fresh evidence directory required')
    fixture = ROOT / 'Tests/Fixtures/LegacyRubySemantics/legacy_class_semantics.rb'
    boundary = HERE.parent / 'runtime-controller-boundary-mri'
    broker = PROTOTYPE / 'app/session-signal-broker.c'
    sources = [Path(__file__).resolve(), HERE / 'host.c', HERE / 'README.md',
               fixture, HERE.parent / 'mri-fixture-host.c', HERE.parent / 'stdio-mri/run.py',
               boundary / 'shim.cpp', boundary / 'shim.h', broker, broker.with_suffix('.h'),
               PROTOTYPE / 'app/session-runtime.cpp', PROTOTYPE / 'app/session-runtime.h', bp]
    pins = []
    for name, expected in build['inputSHA256'].items():
        path = bp.parent / 'inputs' / name
        pins.append({'path': str(path), 'expected': expected, 'actual': sha(path)})
        sources.append(path)
    record = build['results']['18']
    library = Path(record['dylib'])
    pins.append({'path': str(library), 'expected': record['dylibSHA256'], 'actual': sha(library)})
    sources.append(library)
    for name, expected in record['patchedSHA256'].items():
        path = bp.parent / 'ruby18' / name
        pins.append({'path': str(path), 'expected': expected, 'actual': sha(path)})
        sources.append(path)
    for entries in [build['cachedPatchedSourceFiles']['18'], build['cachedMakefiles'], build['cachedArchives']]:
        for entry in entries.values():
            path = Path(entry['path'])
            pins.append({'path': str(path), 'expected': entry['sha256'], 'actual': sha(path)})
            sources.append(path)
    if any(p['actual'] != p['expected'] for p in pins):
        parser.error('Core input, source, dylib or original cache pin mismatch')
    before = {str(p): sha(p) for p in sources}
    out.mkdir(parents=True)
    frozen = out / 'frozen'; frozen.mkdir()
    for path in sources:
        if path in [library] or path.parent == bp.parent / 'ruby18':
            continue
        name = 'core-build-receipt.json' if path == bp else path.name
        if path == HERE.parent / 'stdio-mri/run.py':
            name = 'stdio-common-run.py'
        if path in [Path(e['path']) for e in build['cachedMakefiles'].values()] or path.suffix == '.a':
            continue
        target = frozen / name
        if target.exists() and sha(target) != sha(path):
            # Keep every distinct cached source separately from frozen inputs.
            target = frozen / ('cached-' + name)
        shutil.copy2(path, target)
    (frozen / 'source-pins.json').write_text(json.dumps(before, indent=2) + '\n')
    executable = out / 'legacy-semantics-host'
    compilation, simcalls = [], []
    raw = None; failure = None; booted = False; text = ''; output = ''; errors = ''
    try:
        target = platform.machine() + '-apple-ios18.0-simulator'
        units = [('session-signal-broker.c', 'clang', ['-Drpgmr_signal_broker_begin=fixture_real_broker_begin']),
                 ('host.c', 'clang', ['-Wno-unused-function']),
                 ('session-runtime.cpp', 'clang++', ['-std=c++17']),
                 ('shim.cpp', 'clang++', ['-std=c++17'])]
        for name, compiler, flags in units:
            row = call(['xcrun', '--sdk', 'iphonesimulator', compiler, '-target', target,
                        '-O0', '-g', '-Wall', '-Wextra', '-Werror', '-iquote', frozen, *flags,
                        '-c', frozen / name, '-o', out / (name + '.o')], out / (name + '-build'), 60)
            compilation.append(row)
            if row['exit_code'] or row['timeout']:
                raise RuntimeError('Host object compilation failed: ' + name)
        row = call(['xcrun', '--sdk', 'iphonesimulator', 'clang++', '-target', target,
                    *[out / (name + '.o') for name, _, _ in units], '-o', executable], out / 'host-link', 60)
        compilation.append(row)
        if row['exit_code'] or row['timeout']:
            raise RuntimeError('Host link failed')
        devices = json.loads(subprocess.check_output(['xcrun', 'simctl', 'list', 'devices', '-j']))
        device = next(d for group in devices['devices'].values() for d in group if d['udid'] == SIMULATOR)
        if device['state'] != 'Shutdown':
            raise RuntimeError('Owned simulator must be Shutdown; refuse active cohort takeover')
        row = call(['xcrun', 'simctl', 'boot', SIMULATOR], out / 'simulator-boot')
        simcalls.append(row); booted = row['exit_code'] == 0
        if not booted or row['timeout']:
            raise RuntimeError('Simulator boot failed')
        row = call(['xcrun', 'simctl', 'bootstatus', SIMULATOR, '-b'], out / 'simulator-ready', 60)
        simcalls.append(row)
        if row['exit_code'] or row['timeout']:
            raise RuntimeError('Simulator readiness failed')
        work = out / 'MRI18'; work.mkdir()
        raw = call(['xcrun', 'simctl', 'spawn', SIMULATOR, executable, library, work,
                    frozen / fixture.name], work / 'process', 60)
        text = Path(raw['stdout']).read_text(errors='replace')
        output = (work / 'private-out').read_text(errors='replace')
        errors = (work / 'private-err').read_text(errors='replace')
        required = ['LEGACY_SEMANTICS_EVAL state=0',
                    'LEGACY_ASSERTIONS PASS checks=32 warningCapturePositiveControl=1 idWarningAbsent=1',
                    'LEGACY_CLEANUP status=0 errno=0 complete=1 pending=0',
                    'LEGACY_LIFECYCLE PASS boundary=1 retired=1 descriptorsClosed=1 dlclose=1',
                    'LEGACY_RESULT PASS processDiscarded=1 games=0']
        if raw['exit_code'] or raw['timeout'] or any(line not in text.splitlines() for line in required):
            raise RuntimeError('Host evaluation or lifecycle assertion failed')
        if output != 'PASS legacy_class_semantics checks=32\n':
            raise RuntimeError('Ruby assertion count/output mismatch')
        if errors.count('LEGACY_STDERR_POSITIVE_CONTROL\n') != 1 or 'deprecated' in errors:
            raise RuntimeError('Private stderr positive control or warning check failed')
    except Exception as error:
        failure = repr(error)
    finally:
        if booted:
            simcalls.append(call(['xcrun', 'simctl', 'shutdown', SIMULATOR], out / 'simulator-shutdown', 60))
    unchanged = {p: {'before': digest, 'after': sha(Path(p)), 'unchanged': digest == sha(Path(p))}
                 for p, digest in before.items()}
    passed = not failure and all(p['unchanged'] for p in unchanged.values()) and all(
        row['exit_code'] == 0 and not row['timeout'] for row in simcalls)
    receipt = {'status': 'pass' if passed else 'fail', 'failure': failure,
               'buildReceipt': str(bp), 'buildReceiptSHA256': args.build_receipt_sha256,
               'coreMRI18SHA256': record['dylibSHA256'], 'fixtureSHA256': before[str(fixture)],
               'assertions': 32 if passed else None, 'rubyStdout': output, 'rubyStderr': errors,
               'stderrPositiveControl': errors.count('LEGACY_STDERR_POSITIVE_CONTROL\n') == 1,
               'idWarningAbsent': passed, 'pins': pins, 'inputs': unchanged,
               'compilation': compilation, 'simulator': SIMULATOR, 'simulatorCalls': simcalls,
               'execution': raw, 'hostStdout': text,
               'limits': ['One pure MRI18 process, no app/game/device',
                          'No benchmark or MRI19/31 claim', 'Core and original cache/source hashes checked before and after',
                          'Real private lifecycle controller and broker; shared existing C helpers for API/init/source/images']}
    (out / 'receipt.json').write_text(json.dumps(receipt, indent=2) + '\n')
    print(json.dumps({'status': receipt['status'], 'failure': failure, 'receipt': str(out / 'receipt.json')}))
    return 0 if passed else 1

if __name__ == '__main__':
    raise SystemExit(main())
