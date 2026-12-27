#!/usr/bin/env python3
"""Pure MRI18 A/B: candidate first, baseline negative only for timer ownership."""
from pathlib import Path
import argparse, datetime, hashlib, importlib.util, json, shutil, subprocess

HERE = Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location('guard_runner', HERE.parent / 'env-mri/run-snapshot-guards.py')
UTIL = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(UTIL)
SIM = UTIL.SIM
CASES = ['cpu-fairness', 'pass', 'sleep', 'pipe', 'kill-ensure', 'critical', 'join-error']
sha = UTIL.sha

def inspect(result, negative):
    import re
    text = Path(result['stdout']).read_text(errors='replace')
    timers = re.findall(r'^SCHEDULER18_HOST_TIMER cycle=(\d+) stage=(\S+) clean=(\d+)$', text, re.M)
    semantics = re.findall(r'^SCHEDULER18_CASE name=(\S+) PASS .*$', text, re.M)
    fixtures = re.findall(r'^SCHEDULER18_FIXTURE cycle=(\d+) state=(\d+)$', text, re.M)
    resources = re.findall(r'^RESOURCE_GATE cycle=(\d+) clean=(\d+) threadsDelta=(-?\d+) fdsDelta=(-?\d+) tlsLost=(-?\d+)$', text, re.M)
    unloads = re.findall(r'^UNLOAD cycle=(\d+) dlclose=(\d+) noLoad=(\d+) rubyImages=(\d+)$', text, re.M)
    contexts = re.findall(r'^HOST_SIGNAL_CONTEXT_GATE stage=(\S+) clean=(\d+) .+$', text, re.M)
    stages = ['before-vm', 'after-init', 'after-thread-fixture', 'after-ruby-cleanup-before-host-restore']
    timer_shape = [(c, s) for c, s, _ in timers] == [(str(c), s) for c in range(2) for s in stages]
    timer_clean = timer_shape and all(g == '1' for _, _, g in timers)
    negative_timer = timer_shape and all(g == '1' for _, s, g in timers if s == 'before-vm') and any(g == '0' for _, s, g in timers if s != 'before-vm')
    semantic_clean = semantics == CASES * 2 and fixtures == [('0', '0'), ('1', '0')] and len(re.findall(r'^SCHEDULER18_SEMANTICS PASS$', text, re.M)) == 2
    resource_clean = resources == [(str(c), '1', '0', '0', '0') for c in range(2)] and unloads == [(str(c), '0', '0', '0') for c in range(2)]
    signal_clean = contexts == [('before-dispose', '1'), ('after-dispose', '1')] * 2
    expected = 'FAIL' if negative else 'PASS'
    passed = not result['timed_out'] and result['exit_code'] == (1 if negative else 0) and semantic_clean and resource_clean and signal_clean and (negative_timer if negative else timer_clean) and bool(re.search(r'^SCHEDULER18_RESULT ' + expected + '$', text, re.M))
    result.update(pass_=bool(passed), negativeControl=negative, semanticClean=semantic_clean, timerClean=timer_clean, negativeTimerObserved=negative_timer, resourceClean=resource_clean, signalClean=signal_clean, timers=timers, cases=semantics, fixtures=fixtures, resourceGates=resources, unloads=unloads, signalGates=contexts)
    return result

def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--candidate-receipt', type=Path, required=True)
    ap.add_argument('--baseline-receipt', type=Path, required=True)
    ap.add_argument('--output', type=Path, required=True)
    args = ap.parse_args()
    allowed = {'candidate': Path('/tmp/rpgmr-isolated-mri-v19-cooperative18-sim-20261002/receipt.json').resolve(), 'baseline': Path('/tmp/rpgmr-isolated-mri-v17-env-guards-sim-20261002/receipt.json').resolve()}
    paths = {'candidate': args.candidate_receipt.resolve(), 'baseline': args.baseline_receipt.resolve()}
    if paths != allowed: ap.error('Only assigned candidate v19 and baseline v17 receipts permitted')
    out = args.output.resolve()
    if out.exists(): ap.error('Output must be new')
    out.mkdir(parents=True)
    frozen = out / 'frozen'
    inputs = {}; calls = []; records = []; failure = None; booted = False; initial = None; compilation = None
    def pin(source, dest=None, expected=None):
        source = Path(source).resolve(); actual = sha(source)
        if expected is not None and actual != expected: raise RuntimeError('Pin mismatch: ' + str(source))
        if dest:
            dest.parent.mkdir(parents=True, exist_ok=True); shutil.copy2(source, dest)
            if sha(dest) != actual: raise RuntimeError('Copy mismatch: ' + str(source))
        prior = inputs.get(str(source))
        if prior and prior['beforeSHA256'] != actual: raise RuntimeError('Shared input changed: ' + str(source))
        inputs[str(source)] = {'beforeSHA256': actual, 'expectedSHA256': expected, 'frozen': str(dest) if dest else None}
    try:
        for source, rel in [(HERE/'host.c', 'tests/scheduler18/host.c'), (HERE/'fixture.rb', 'tests/scheduler18/fixture.rb'), (HERE.parent/'mri-fixture-host.c', 'tests/mri-fixture-host.c'), (Path(__file__), 'tests/scheduler18/run.py'), (HERE.parent/'env-mri/run-snapshot-guards.py', 'tests/env-mri/run-snapshot-guards.py')]: pin(source, frozen/rel)
        libraries = {}
        for kind, path in paths.items():
            build = json.loads(path.read_text())
            if build.get('status') != 'built' or build.get('platform') != 'iphonesimulator' or '18' not in build['results']: raise RuntimeError('Invalid MRI18 build receipt')
            if kind == 'candidate' and build.get('ruby18Scheduler') != 'cooperative': raise RuntimeError('Candidate scheduler must be explicitly cooperative')
            if kind == 'baseline' and build.get('ruby18Scheduler', 'baseline') not in ['baseline', None]: raise RuntimeError('Negative must retain baseline scheduler')
            pin(path, frozen/kind/'receipt.json')
            for name, digest in build['inputSHA256'].items(): pin(path.parent/'inputs'/name, frozen/kind/'inputs'/name, digest)
            record = build['results']['18']; lib = frozen/kind/'ruby18-session-zone.dylib'
            pin(record['dylib'], lib, record['dylibSHA256']); libraries[kind] = lib
            for name, digest in record['patchedSHA256'].items(): pin(path.parent/'ruby18'/name, frozen/kind/'ruby18'/name, digest)
            pin(path.parent/'ruby18'/record['coreTarget'], expected=record['coreSHA256'])
            pin(record['staticExtensionArchive'], expected=record['staticExtensionSHA256'])
            for values in build.get('cachedPatchedSourceFiles', {}).values():
                for value in values.values(): pin(value['path'], expected=value['sha256'])
            for group in ['cachedMakefiles', 'cachedArchives']:
                for value in build.get(group, {}).values(): pin(value['path'], expected=value['sha256'])
        for f in frozen.rglob('*'):
            if f.is_file(): f.chmod(f.stat().st_mode & ~0o222)
        host = out/'scheduler18-host'
        compilation = UTIL.call(['xcrun', '--sdk', 'iphonesimulator', 'clang', '-target', 'arm64-apple-ios18.0-simulator', '-g', '-O0', '-Wall', '-Wextra', frozen/'tests/scheduler18/host.c', '-o', host], out/'host-build')
        if compilation['exit_code'] or compilation['timed_out']: raise RuntimeError('Host compilation failed')
        inventory = json.loads(subprocess.check_output(['xcrun', 'simctl', 'list', 'devices', '-j']))
        initial = next(d for values in inventory['devices'].values() for d in values if d['udid'] == SIM)
        if initial['state'] != 'Shutdown': raise RuntimeError('Assigned simulator is not Shutdown; refusing takeover')
        boot = UTIL.call(['xcrun', 'simctl', 'boot', SIM], out/'simulator-boot'); calls.append(boot); booted = boot['exit_code'] == 0
        if not booted: raise RuntimeError('Simulator boot failed')
        wait = UTIL.call(['xcrun', 'simctl', 'bootstatus', SIM, '-b'], out/'simulator-bootstatus', timeout=60); calls.append(wait)
        if wait['exit_code'] or wait['timed_out']: raise RuntimeError('Simulator bootstatus failed')
        for kind in ['candidate', 'baseline']:
            result = inspect(UTIL.call(['xcrun', 'simctl', 'spawn', SIM, host, libraries[kind], frozen/'tests/scheduler18/fixture.rb'], out/kind, timeout=30), kind == 'baseline')
            result.update(kind=kind, librarySHA256=sha(libraries[kind])); records.append(result)
            print(kind + ' ' + ('PASS' if result['pass_'] else 'FAIL') + ' semantics=' + str(result['semanticClean']) + ' resource=' + str(result['resourceClean']), flush=True)
            if not result['pass_']: raise RuntimeError(kind + ' failed; stop before any further VM cohort')
    except Exception as error: failure = str(error)
    finally:
        if booted: calls.append(UTIL.call(['xcrun', 'simctl', 'shutdown', SIM], out/'simulator-shutdown'))
    for path, record in inputs.items():
        record['afterSHA256'] = sha(Path(path)); record['unchanged'] = record['afterSHA256'] == record['beforeSHA256']
        if record['frozen']: record['frozenSHA256'] = sha(Path(record['frozen'])); record['frozenUnchanged'] = record['frozenSHA256'] == record['beforeSHA256']
    final = None
    try:
        inventory = json.loads(subprocess.check_output(['xcrun', 'simctl', 'list', 'devices', '-j']))
        final = next(d for values in inventory['devices'].values() for d in values if d['udid'] == SIM)
    except Exception as error:
        failure = failure or ('Cannot verify final simulator state: ' + str(error))
    unchanged = all(x['unchanged'] and x.get('frozenUnchanged', True) for x in inputs.values())
    good = not failure and len(records) == 2 and all(r['pass_'] for r in records) and unchanged and all(c['exit_code'] == 0 and not c['timed_out'] for c in calls) and final is not None and final['state'] == 'Shutdown'
    receipt = {'status':'pass' if good else 'fail', 'createdUTC':datetime.datetime.now(datetime.timezone.utc).isoformat(), 'failure':failure, 'scope':'Pure MRI18 simulator child; synthetic fixture; no app, game, bindings rebuild or physical device', 'simulator':SIM, 'initialSimulator':initial, 'finalSimulator':final, 'simulatorCalls':calls, 'build':compilation, 'inputs':inputs, 'records':records, 'limits':['Two VMs per process, candidate process before baseline process', 'Baseline is expected negative only for timer ownership; semantics and strict resource/unload gates must pass', 'CPU-loop fairness is bounded synthetic progress, not wall-clock fairness or game performance', 'Thread.critical region tests MRI interpreter preemption, not an uninterruptible native extension', 'No default scheduler or app policy promotion']}
    (out/'receipt.json').write_text(json.dumps(receipt, indent=2)+'\n')
    print('Receipt ' + str(out/'receipt.json')); return 0 if good else 1

if __name__ == '__main__': raise SystemExit(main())
