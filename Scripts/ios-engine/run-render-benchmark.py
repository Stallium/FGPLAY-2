#!/usr/bin/env python3
"""Prepare or run a synthetic RGSS render baseline on a NEW dedicated simulator.

Default mode prints a plan only. No build, user assets, physical devices or UI
automation. --execute creates a new simulator and installs the supplied package.
Keep baseline and profiler runs separate; coordinate against other CPU benchmarks.
"""
import argparse
import csv
import datetime
import hashlib
import json
import math
import os
from pathlib import Path
import plistlib
import re
import shutil
import statistics
import subprocess
import time
import uuid

ROOT = Path(__file__).resolve().parents[2]
BASELINE = ROOT / 'output/control-turbo-hud-reborn-20261004/build55-b/packaged/iphonesimulator/RPG Maker Runner.app'
BASELINE_SHA = 'e736777305180cd18df2baccb3646865fbcb9f52aad612495ebfd2193b4c6af9'
SOURCE = ROOT / 'Tests/Fixtures/RGSSRenderBenchmark/main.rb'
PACK = "require 'zlib';rows=ARGV[1..-1].each_with_index.map{|p,i|s=File.open(p,'rb'){|f|f.read};[i,i==0 ? 'Fixture Configuration' : 'Main',Zlib::Deflate.deflate(s)]};File.open(ARGV[0],'wb'){|f|f.write(Marshal.dump(rows))}"


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def quantile(values, percentile):
    values = sorted(values)
    return values[min(len(values) - 1, max(0, math.ceil(len(values) * percentile) - 1))] if values else None


def analyze_existing(out, receipt, container, compare=None):
    result_root = container / 'Documents/RPGMRRenderBenchmarkOutputs'
    artifact_root = out / 'artifacts'; artifact_root.mkdir(exist_ok=True)
    fixture = container / 'Documents/ImportedGames/RPGMRRenderBenchmark56'
    if not (artifact_root / 'fixture').exists():
        shutil.copytree(fixture, artifact_root / 'fixture')
    receipt['fixtureFilesSHA256'] = {str(p.relative_to(artifact_root / 'fixture')): digest(p) for p in (artifact_root / 'fixture').rglob('*') if p.is_file()}
    if not (artifact_root / 'framebuffers').exists():
        shutil.copytree(result_root, artifact_root / 'framebuffers')
    traces = list(container.glob('Library/Application Support/GameData/*/Runtime/frame-pacing.csv'))
    if len(traces) != 1:
        raise RuntimeError('Expected one fresh fixture full frame trace; found ' + str(len(traces)))
    runtime_root = traces[0].parent
    if not (artifact_root / 'runtime').exists():
        shutil.copytree(runtime_root, artifact_root / 'runtime')
    text = (out / 'stdout.log').read_text(errors='replace') + '\n' + (artifact_root / 'runtime/native-runtime.log').read_text(errors='replace')
    err = (out / 'stderr.log').read_text(errors='replace')
    complete = 'RPGMR_RENDER_BENCH_COMPLETE' in text and 'RPGMR_RETIREMENT' in text + err and 'reusable=1' in text + err
    timings = re.findall(r'RPGMR_RENDER_BENCH_TIMING rate=(\d+) begin=(\S+) end=(\S+) measured_ticks=1200 elapsed=(\S+) phase_begin=\S+ frame_begin=(\d+) frame_end=(\d+)', text)
    trace = traces[0].read_text()
    rows = list(csv.DictReader([line for line in trace.splitlines() if not line.startswith('#')]))
    phases = []
    for rate, start, end, elapsed, frame_begin, frame_end in timings:
        selected = [r for r in rows if int(frame_begin) < int(r['update_sequence']) <= int(frame_end) and int(r['target_fps']) == int(rate)]
        stats = {}
        for key in ['outside_update_ms', 'update_before_pacing_ms', 'render_before_pacing_ms', 'limiter_wait_ms', 'presentation_gate_ms', 'update_total_ms', 'update_tail_ms', 'swap_duration_ms']:
            values = [float(r[key]) for r in selected if float(r[key]) >= 0]
            stats[key] = {'observed': len(values), 'mean': statistics.mean(values) if values else None, 'p50': quantile(values, .5), 'p95': quantile(values, .95), 'p99': quantile(values, .99)}
        phases.append({'rate': int(rate), 'relativeUptimeStart': float(start), 'relativeUptimeEnd': float(end), 'frameBegin': int(frame_begin), 'frameEnd': int(frame_end), 'traceSequenceExact': len(selected) == 1200 and {int(r['update_sequence']) for r in selected} == set(range(int(frame_begin) + 1, int(frame_end) + 1)), 'elapsed': float(elapsed), 'effectiveFPS': 1200 / float(elapsed), 'traceRows': len(selected), 'wallClockPhaseMS': stats})
    images = {str(rate): digest(artifact_root / 'framebuffers' / ('frame-' + str(rate) + '.rgba')) for rate in [40, 50, 60]}
    distinct_colors = {}
    for rate in [40, 50, 60]:
        raw = (artifact_root / 'framebuffers' / ('frame-' + str(rate) + '.rgba')).read_bytes()
        if len(raw) != 640 * 480 * 4:
            raise RuntimeError('Framebuffer dimensions/data length mismatch')
        distinct_colors[str(rate)] = len(set(raw[i:i+4] for i in range(0, len(raw), 4)))
    receipt['controlledStalls'] = [{'rate': int(rate), 'tick': int(tick), 'begin': float(start), 'end': float(end), 'actualMS': (float(end) - float(start)) * 1000} for rate, tick, start, end in re.findall(r'RPGMR_RENDER_BENCH_STALL rate=(\d+) tick=(\d+) begin=(\S+) end=(\S+) requested_ms=80', text)]
    receipt.update({'distinctPixelColors': distinct_colors, 'completeMarkerAndCleanRetirement': complete, 'timings': phases, 'framebufferSHA256': images, 'fullTraceRows': len(rows), 'traceWasTruncated': 'truncated=1' in trace.splitlines()[0]})
    receipt['observedPresentationConfiguration'] = {str(rate): {key: sorted(set(row[key] for row in rows if int(row['target_fps']) == rate)) for key in ['milliscale', 'reported_refresh_rate', 'applied_swap_interval', 'externally_paced']} for rate in [40, 50, 60]}
    if compare:
        reference = json.loads((compare / 'receipt.json').read_text())
        receipt['comparison'] = {'reference': str(compare.resolve()), 'fixtureMatches': reference['fixtureSHA256'] == receipt['fixtureSHA256'] and reference['workload'] == receipt['workload'] and reference['runtime'] == receipt['runtime'] and reference['deviceType'] == receipt['deviceType'], 'pixelsEquivalent': reference['framebufferSHA256'] == images, 'presentationConfigurationMatches': reference['observedPresentationConfiguration'] == receipt['observedPresentationConfiguration'], 'referencePassed': reference['status'] == 'PASS', 'bothUnprofiled': not reference['profiled'] and not receipt['profiled']}
    valid = complete and all(n >= 2 for n in distinct_colors.values()) and len(phases) == 3 and all(p['traceSequenceExact'] and p['frameEnd'] - p['frameBegin'] == 1200 for p in phases) and len(rows) >= 3960 and not receipt['traceWasTruncated'] and all(float(r['milliscale']) == 1000 for r in rows)
    if receipt['workload'] == 'stall':
        valid = valid and len(receipt['controlledStalls']) == 30
    if receipt['profiled']:
        valid = valid and receipt.get('sampleExitCode') == 0 and (out / 'cpu-sample.txt').exists()
    if compare:
        valid = valid and receipt['comparison']['referencePassed'] and receipt['comparison']['fixtureMatches'] and receipt['comparison']['pixelsEquivalent'] and receipt['comparison']['presentationConfigurationMatches']
    receipt['artifactFilesSHA256'] = {str(p.relative_to(out)): digest(p) for p in artifact_root.rglob('*') if p.is_file()}
    receipt['status'] = 'PASS' if valid else 'FAIL'
    (out / 'receipt.json').write_text(json.dumps(receipt, indent=2) + '\n')
    if not valid:
        raise RuntimeError('Incomplete benchmark/trace/identity/equivalence; see receipt')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app', type=Path, default=BASELINE)
    parser.add_argument('--expected-app-sha256', help='Required for a non-baseline package')
    parser.add_argument('--expected-native-images-json', type=Path, help='Relative image paths -> SHA256 pins; required for non-baseline')
    parser.add_argument('--output', type=Path, required=True, help='New, nonexistent receipt directory')
    parser.add_argument('--device-type', required=True, help='Exact installed CoreSimulator device type identifier')
    parser.add_argument('--runtime', required=True, help='Exact installed CoreSimulator runtime identifier')
    parser.add_argument('--ruby', default='/usr/bin/ruby', help='CLI Ruby to pack data; never executes the RGSS source')
    parser.add_argument('--workload', choices=['steady', 'stall'], default='steady')
    parser.add_argument('--profile', action='store_true', help='Separate observer run: sample 15s at 10ms and ps at 1Hz')
    parser.add_argument('--compare', type=Path, help='Completed baseline receipt directory for pixel hash comparison')
    parser.add_argument('--execute', action='store_true')
    parser.add_argument('--collect-existing', action='store_true', help='Read-only collection/analysis of an already completed synthetic run')
    args = parser.parse_args()
    app = args.app.resolve()
    info = plistlib.loads((app / 'Info.plist').read_bytes())
    executable = app / info['CFBundleExecutable']
    expected = args.expected_app_sha256
    if app == BASELINE.resolve():
        expected = expected or BASELINE_SHA
    if not expected or digest(executable) != expected:
        parser.error('Package executable hash must match the explicit baseline pin')
    image_pin_file = args.expected_native_images_json or (ROOT / 'Tests/Fixtures/RGSSRenderBenchmark/baseline55b-native-images.json' if app == BASELINE.resolve() else None)
    if image_pin_file is None:
        parser.error('Explicit host/bindings image pins required for non-baseline package')
    pinned_images = json.loads(image_pin_file.read_text())
    native_images = [executable] + [p for p in (app / 'Frameworks').glob('*.framework/*') if p.is_file() and not p.suffix]
    actual_images = {str(p.relative_to(app)): digest(p) for p in native_images}
    if actual_images != pinned_images:
        parser.error('Native app/host/bindings SHA256 differs from pinned image manifest')
    plan = {
        'schemaVersion': 1, 'status': 'prepared-not-executed', 'app': str(app),
        'appExecutableSHA256': digest(executable), 'nativeImagesSHA256': actual_images, 'nativeImagePinFile': str(image_pin_file.resolve()), 'nativeImagePinFileSHA256': digest(image_pin_file), 'buildNumber': info['CFBundleVersion'],
        'fixtureSHA256': digest(SOURCE), 'runtime': args.runtime, 'deviceType': args.device_type,
        'newDedicatedSimulator': True, 'physicalDevices': False, 'userGameDataUsed': False,
        'profiled': args.profile, 'workload': args.workload, 'sprites': 8 if args.workload == 'stall' else 500, 'frameTraceLimit': 24000,
        'warmupTicksPerRate': 120, 'measuredTicksPerRate': 1200, 'rates': [40, 50, 60],
        'notes': ['CPU sampling changes scheduling: compare unprofiled timing separately.',
                  'CSV wall-clock phases do not establish GPU execution time.',
                  'Pixels read back after measured segments; SHA256 compares RGSS framebuffer only.',
                  'No forced GC inside measured loop; production GC remains observable.',
                  'Run serially after other agents release CPU benchmarks.'],
    }
    if args.collect_existing:
        out = args.output.resolve()
        receipt = json.loads((out / 'receipt.json').read_text())
        data_paths = [c['stdout'].strip() for c in receipt['commands'] if 'get_app_container' in c['argv'] and c['argv'][-1] == 'data']
        receipt['priorCollectionResult'] = {'status': receipt['status'], 'error': receipt.pop('error', None)}
        receipt['collectionCorrection'] = 'Read Ruby stdout from native-runtime.log; simctl stdout does not contain private MRI output.'
        analyze_existing(out, receipt, Path(data_paths[0]), args.compare)
        return
    if not args.execute:
        print(json.dumps(plan, indent=2))
        return
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    receipt = dict(plan, status='running', commands=[], createdUTC=datetime.datetime.now(datetime.timezone.utc).isoformat())
    def save():
        (out / 'receipt.json').write_text(json.dumps(receipt, indent=2) + '\n')
    def command(argv, env=None, allow_fail=False):
        result = subprocess.run(argv, capture_output=True, text=True, env=env, timeout=120)
        receipt['commands'].append({'argv': [str(x) for x in argv], 'exitCode': result.returncode, 'stdout': result.stdout, 'stderr': result.stderr})
        save()
        if result.returncode and not allow_fail:
            raise RuntimeError('Command failed: ' + ' '.join(str(x) for x in argv))
        return result.stdout.strip()
    save()
    simulator = None
    sample = None
    pid = None
    bundle = info['CFBundleIdentifier']
    try:
        # New simulator is necessary: never reuse a user library or another agent's session.
        simulator = command(['xcrun', 'simctl', 'create', 'RPGMR-render-bench-' + str(uuid.uuid4())[:8], args.device_type, args.runtime])
        receipt['simulator'] = simulator
        command(['xcrun', 'simctl', 'boot', simulator])
        command(['xcrun', 'simctl', 'bootstatus', simulator, '-b'])
        command(['xcrun', 'simctl', 'install', simulator, str(app)])
        installed_app = Path(command(['xcrun', 'simctl', 'get_app_container', simulator, bundle, 'app']))
        installed_images = {name: digest(installed_app / name) for name in pinned_images}
        receipt['installedNativeImagesSHA256'] = installed_images
        if installed_images != pinned_images:
            raise RuntimeError('Installed native image identity differs from package pin')
        container = Path(command(['xcrun', 'simctl', 'get_app_container', simulator, bundle, 'data']))
        fixture = container / 'Documents/ImportedGames/RPGMRRenderBenchmark56'
        (fixture / 'Data').mkdir(parents=True)
        shutil.copy2(SOURCE, fixture / 'fixture-main.rb')

        (fixture / 'Game.ini').write_text('[Game]\nLibrary=RGSS102E.dll\nScripts=Data/Scripts.rxdata\nTitle=RPGMRRenderBenchmark56\nRTP1=\nRTP2=\nRTP3=\n')
        result_root = container / 'Documents/RPGMRRenderBenchmarkOutputs'
        result_root.mkdir()
        def ruby_literal(value):
            return "'" + str(value).replace('\\', '\\\\').replace("'", "\\'") + "'"
        configuration = 'module RPGMRRenderBenchmarkConfig; OUTPUT = ' + ruby_literal(result_root) + '; WORKLOAD = ' + ruby_literal(args.workload) + '; end\n'
        (fixture / 'fixture-configuration.rb').write_text(configuration)
        receipt['configurationSource'] = configuration
        command([args.ruby, '-e', PACK, str(fixture / 'Data/Scripts.rxdata'), str(fixture / 'fixture-configuration.rb'), str(fixture / 'fixture-main.rb')])
        env = dict(os.environ)
        env.update({
            'SIMCTL_CHILD_RPGMR_IOS_FIXTURE_GAME_PATH': str(fixture),
            'SIMCTL_CHILD_RPGMR_IOS_FIXTURE_PROFILE': 'generic_xp_fixture',
            'SIMCTL_CHILD_RPGMR_IOS_AUTOMATION_FIXTURE_AUTOLAUNCH': '1',
            'SIMCTL_CHILD_RPGMR_FRAME_TRACE_LIMIT': '24000',
        })
        receipt['environment'] = {k: v for k, v in env.items() if k.startswith('SIMCTL_CHILD_RPGMR_')}
        stdout = out / 'stdout.log'
        stderr = out / 'stderr.log'
        launch = command(['xcrun', 'simctl', 'launch', '--stdout=' + str(stdout), '--stderr=' + str(stderr), simulator, bundle], env)
        match = re.search(r':\s*(\d+)\s*$', launch)
        if not match:
            raise RuntimeError('No launched process PID')
        pid = int(match.group(1)); receipt['pid'] = pid; save()
        deadline = time.monotonic() + 160
        observations = []
        complete = False
        while time.monotonic() < deadline:
            text = stdout.read_text(errors='replace') if stdout.exists() else ''
            managed_logs = list(container.glob('Library/Application Support/GameData/*/Runtime/native-runtime.log'))
            if len(managed_logs) == 1:
                text += '\n' + managed_logs[0].read_text(errors='replace')
            err = stderr.read_text(errors='replace') if stderr.exists() else ''
            if re.search(r'\d{3}:Main:\d+:.*(?:Error|uninitialized|undefined)', err):
                raise RuntimeError('Synthetic fixture raised before successful completion; see stderr')
            if args.profile and sample is None and 'RPGMR_RENDER_BENCH_MEASURE rate=40' in text:
                sample_argv = ['/usr/bin/sample', str(pid), '15', '10', '-file', str(out / 'cpu-sample.txt')]
                sample = subprocess.Popen(sample_argv, stdout=(out / 'sample.stdout').open('w'), stderr=(out / 'sample.stderr').open('w'))
                receipt['sampleCommand'] = sample_argv; save()
            if args.profile:
                ps = subprocess.run(['/bin/ps', '-p', str(pid), '-o', 'pid=,pcpu=,time=,rss='], capture_output=True, text=True)
                observations.append({'monotonic': time.monotonic(), 'ps': ps.stdout.strip()})
            if 'RPGMR_RENDER_BENCH_COMPLETE' in text and 'RPGMR_RETIREMENT' in text + err and 'reusable=1' in text + err:
                complete = True
                break
            time.sleep(1)
        if sample:
            receipt['sampleExitCode'] = sample.wait(timeout=25)
        (out / 'cpu-observations.json').write_text(json.dumps(observations, indent=2) + '\n')
        analyze_existing(out, receipt, container, args.compare)
    except Exception as exc:
        receipt.update(status='FAIL', error=str(exc)); save(); raise
    finally:
        # Leave an isolated simulator and its artifacts for inspection; shut it down.
        # No user app/library exists here and no pre-existing simulator is changed.
        if sample and sample.poll() is None:
            sample.terminate()
        if simulator:
            command(['xcrun', 'simctl', 'shutdown', simulator], allow_fail=True)
        save()


if __name__ == '__main__':
    main()
