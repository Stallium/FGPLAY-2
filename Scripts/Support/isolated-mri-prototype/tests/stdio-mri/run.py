#!/usr/bin/env python3
"""Two disposable pure MRI sessions; no process STDIO/ENV restoration."""
import argparse, hashlib, json, os, platform, re, shutil, signal, subprocess, time
from pathlib import Path

HERE = Path(__file__).resolve().parent
SIMULATOR = 'F4AA533F-B05E-4326-B1FC-37AEBF751939'

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def call(command, base, timeout=30):
    start = time.monotonic()
    child = subprocess.Popen([str(x) for x in command], stdout=subprocess.PIPE,
                             stderr=subprocess.PIPE, start_new_session=True)
    timed = False
    try:
        stdout, stderr = child.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        timed = True
        os.killpg(child.pid, signal.SIGKILL)
        stdout, stderr = child.communicate()
    base.with_suffix('.stdout.txt').write_bytes(stdout)
    base.with_suffix('.stderr.txt').write_bytes(stderr)
    return {'command': [str(x) for x in command], 'exit_code': child.returncode,
            'timeout': timed, 'seconds': round(time.monotonic() - start, 3),
            'stdout': str(base.with_suffix('.stdout.txt')), 'stderr': str(base.with_suffix('.stderr.txt'))}

def inspect(result, work):
    text = Path(result['stdout']).read_text(errors='replace')
    result['evals'] = re.findall(r'^STDIO_EVAL stage=(\S+) state=(\d+)$', text, re.M)
    result['unloads'] = re.findall(r'^UNLOAD cycle=(\d+) dlclose=0 noLoad=0 rubyImages=0$', text, re.M)
    result['resources'] = re.findall(r'^RESOURCE_GATE cycle=(\d+) clean=(\d+) .+$', text, re.M)
    result['host_gates'] = re.findall(r'^HOST_STDIO_GATE stage=(\S+) clean=(\d+) .+$', text, re.M)
    result['signal_context'] = re.findall(r'^HOST_SIGNAL_CONTEXT_GATE stage=(\S+) clean=(\d+) .+$', text, re.M)
    result['initializations'] = re.findall(r'^PRIVATE_STDIO_INIT cycle=(\d+) result=0 beforeRubyInit=1 fdFresh=1$', text, re.M)
    result['environment_initializations'] = len(re.findall(r'^PRIVATE_ENV_INIT result=0 callerCopyReleased=1$', text, re.M))
    result['destroys'] = re.findall(r'^PRIVATE_STDIO_DESTROY cycle=(\d+) result=0 afterZoneDispose=1$', text, re.M)
    result['cleanup'] = re.findall(r'^STDIO_CLEANUP cycle=(\d+) result=0 restoreHost=0$', text, re.M)
    expected_steps = {'fixture-loaded', 'fresh', 'input', 'output', 'dup', 'fcntl', 'reopen-path', 'reopen-existing', 'reopen-io', 'gc', 'close'}
    result['files'] = {str(p.relative_to(work)): {'sha256': sha(p), 'bytes': p.stat().st_size}
                       for p in work.rglob('*') if p.is_file()}
    result['ruby_sessions'] = []
    for name in ['A', 'B']:
        path = work / name / 'ruby-results'
        log = path.read_text(errors='replace') if path.exists() else ''
        checks = re.findall(r'^STDIO_CHECK (\S+) (PASS|FAIL)$', log, re.M)
        expected = {'session-in': b'alpha\nbeta\nRAW-TAIL\n', 'session-out': b'WRITE|RAW|ALIAS|DUP|',
                    'path-reopen': b'PATH|', 'existing-reopen': b'REPLACED|', 'io-reopen': b'IO|GC|', 'gc-file': b'99'}
        matches = {file: (work / name / file).exists() and (work / name / file).read_bytes() == contents
                   for file, contents in expected.items()}
        # session-zone.c intentionally reports pending allocations BEFORE
        # destroying its private zone. It must reach the PRIVATE error file,
        # not the host. The fixture itself checks exact pre-cleanup bytes.
        error_path = work / name / 'session-err'
        error_bytes = error_path.read_bytes() if error_path.exists() else b''
        matches['session-err'] = bool(re.fullmatch(
            rb'PRIVATE-ERR\|RPGMR_ZONE pending_blocks=[0-9]+ pending_bytes=[0-9]+\n', error_bytes))
        result['ruby_sessions'].append({'session': name, 'checks': checks,
                                       'oracle': re.findall(r'^STDIO_ORACLE (.+)$', log, re.M),
                                       'file_matches': matches, 'private_error_log': error_bytes.decode(errors='replace'),
                                       'pass': len(checks) >= 39 and all(v == 'PASS' for _, v in checks) and all(matches.values())})
    host_expected = {'host-in': b'HOST_INPUT', 'host-out': b'HOST_OUT_BASE', 'host-err': b'HOST_ERR_BASE',
                     'host-open-during': b'HOST_LATER', 'host-open-live-image': b'LIVE'}
    result['host_file_matches'] = {file: (work / file).exists() and (work / file).read_bytes() == contents
                                   for file, contents in host_expected.items()}
    result['pass'] = bool(result['exit_code'] == 0 and not result['timeout']
                          and re.search(r'^STDIO_RESULT PASS .*restoreStdioCalls=0 restoreEnvironmentCalls=0$', text, re.M)
                          and result['unloads'] == ['0', '1'] and result['initializations'] == ['0', '1']
                          and result['destroys'] == ['0', '1'] and result['cleanup'] == ['0', '1']
                          and result['environment_initializations'] == 2
                          and len(result['resources']) == 2 and all(v == '1' for _, v in result['resources'])
                          and len(result['signal_context']) == 4 and all(v == '1' for _, v in result['signal_context'])
                          and len(result['host_gates']) >= 20 and all(v == '1' for _, v in result['host_gates'])
                          and len(result['evals']) == 22 and expected_steps == {s for s, _ in result['evals']}
                          and all(v == '0' for _, v in result['evals'])
                          and all(s['pass'] for s in result['ruby_sessions']) and all(result['host_file_matches'].values()))
    return result

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--build-receipt', required=True, type=Path)
    parser.add_argument('--output', required=True, type=Path)
    parser.add_argument('--variants', nargs='+', choices=['18', '19', '31'], default=['18'])
    parser.add_argument('--execute-confirmed', action='store_true', help='Only after root confirms this exact build and simulator ownership')
    args = parser.parse_args()
    if not args.execute_confirmed:
        parser.error('Explicit coordinated build confirmation required before executing any VM')
    out = args.output.resolve()
    if out.exists():
        parser.error('Output must be new; never overwrite evidence')
    buildpath = args.build_receipt.resolve()
    build = json.loads(buildpath.read_text())
    if build.get('status') != 'built' or build.get('platform') != 'iphonesimulator' or \
       build.get('environmentIsolationABI') != 1 or build.get('standardStreamsABI') != 1 or \
       not set(args.variants) <= set(build.get('results', {})):
        parser.error('Built simulator receipt with both ENV and STDIO ABI1 required')
    # A mixed requested cohort always tries MRI18 first; each failure stops.
    variants = sorted(args.variants, key=['18', '19', '31'].index)
    out.mkdir(parents=True)
    frozen = out / 'frozen'
    frozen.mkdir()
    sources = [HERE / 'host.c', HERE / 'fixture.rb', HERE / 'EXPECTATIONS.md',
               HERE / 'run.py', HERE.parent / 'mri-fixture-host.c', buildpath]
    before = {str(p): sha(p) for p in sources}
    for p in sources:
        shutil.copy2(p, frozen / ('core-build-receipt.json' if p == buildpath else p.name))
    pins = []
    for name, expected in build['inputSHA256'].items():
        p = buildpath.parent / 'inputs' / name
        before[str(p)] = sha(p)
        pins.append({'path': str(p), 'expected': expected, 'actual': sha(p), 'pass': sha(p) == expected})
    for version in variants:
        record = build['results'][version]
        p = Path(record['dylib'])
        before[str(p)] = sha(p)
        pins.append({'path': str(p), 'expected': record['dylibSHA256'], 'actual': sha(p), 'pass': sha(p) == record['dylibSHA256']})
        link = buildpath.parent / ('ruby' + version + '-stdio-link.json')
        verification = json.loads(link.read_text())
        before[str(link)] = sha(link)
        if not verification.get('pass') or verification['sha256'] != record['dylibSHA256']:
            parser.error('STDIO link proof missing or wrong identity')
        shutil.copy2(link, frozen / link.name)
    if not all(p['pass'] for p in pins):
        parser.error('Frozen core/library pin mismatch')
    records, simcalls, failure = [], [], None
    host = out / 'stdio-fixture-host'
    compilation = call(['xcrun', '--sdk', 'iphonesimulator', 'clang', '-target',
                        platform.machine() + '-apple-ios18.0-simulator', '-g', '-O0', '-Wall', '-Wextra',
                        frozen / 'host.c', '-o', host], out / 'host-build')
    booted = False
    initial = None
    try:
        if compilation['exit_code'] != 0 or compilation['timeout']:
            raise RuntimeError('Test host compilation failed')
        inventory = json.loads(subprocess.check_output(['xcrun', 'simctl', 'list', 'devices', '-j']))
        device = next(x for group in inventory['devices'].values() for x in group if x['udid'] == SIMULATOR)
        initial = device['state']
        if initial != 'Shutdown':
            raise RuntimeError('Assigned simulator not Shutdown; refusing ownership takeover')
        boot = call(['xcrun', 'simctl', 'boot', SIMULATOR], out / 'simulator-boot')
        simcalls.append(boot)
        booted = boot['exit_code'] == 0
        if not booted or boot['timeout']:
            raise RuntimeError('Owned simulator boot failed')
        ready = call(['xcrun', 'simctl', 'bootstatus', SIMULATOR, '-b'], out / 'simulator-ready', timeout=60)
        simcalls.append(ready)
        if ready['exit_code'] != 0 or ready['timeout']:
            raise RuntimeError('Owned simulator readiness failed')
        for version in variants:
            work = out / ('MRI' + version)
            work.mkdir()
            record = build['results'][version]
            result = inspect(call(['xcrun', 'simctl', 'spawn', SIMULATOR, host, record['dylib'], work,
                                   frozen / 'fixture.rb'], work / 'process'), work)
            result.update(version=version, library=record['dylib'], library_sha256=record['dylibSHA256'])
            records.append(result)
            print(('PASS' if result['pass'] else 'FAIL') + ' MRI' + version, flush=True)
            if not result['pass']:
                raise RuntimeError('First behavioral/gate failure: stop and report root, no waiver')
    except Exception as error:
        failure = repr(error)
    finally:
        if booted:
            simcalls.append(call(['xcrun', 'simctl', 'shutdown', SIMULATOR], out / 'simulator-shutdown'))
    unchanged = {p: {'before': value, 'after': sha(Path(p)), 'unchanged': value == sha(Path(p))}
                 for p, value in before.items()}
    passed = not failure and len(records) == len(variants) and all(r['pass'] for r in records) and \
             all(p['unchanged'] for p in unchanged.values()) and all(c['exit_code'] == 0 and not c['timeout'] for c in simcalls)
    receipt = {'status': 'pass' if passed else 'fail', 'scope': 'Two pure MRI sessions per dialect, NO process STDIO/ENV restoration',
               'failure': failure, 'core_build_receipt': str(buildpath), 'core_build_receipt_sha256': sha(buildpath),
               'pins': pins, 'inputs': unchanged, 'frozen': {p.name: sha(p) for p in frozen.iterdir()},
               'host_sha256': sha(host) if host.exists() else None, 'compilation': compilation,
               'simulator': SIMULATOR, 'simulator_initial_state': initial, 'simulator_calls': simcalls,
               'records': records, 'limits': ['Signals restored by existing helper; not signal-isolation acceptance',
               'Pure MRI only: no apps/games/bindings/device/user data', 'No arbitrary FILE/open/pselect/ioctl-noarg/syscall18 coverage',
               'No performance or 41-VM stability claim', 'Host buffers deliberately pending; child _exit avoids libc exit flush']}
    (out / 'receipt.json').write_text(json.dumps(receipt, indent=2) + '\n')
    print(str(out / 'receipt.json'))
    return 0 if passed else 1

if __name__ == '__main__':
    raise SystemExit(main())
