#!/usr/bin/env python3
"""Bounded disposable-process fixture runner. Never starts a user game."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import signal
import shutil
import subprocess
import time
import tempfile
import platform

HERE = Path(__file__).resolve().parent
WORKSPACE = next((p for p in HERE.parents if (p/'project.yml').is_file() and (p/'Sources').is_dir()), None)

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def execute(command, cwd, environment, timeout):
    start = time.monotonic()
    process = subprocess.Popen([str(arg) for arg in command], cwd=cwd, env=environment,
                               stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                               text=True, start_new_session=True)
    timed_out = False
    try:
        stdout, stderr = process.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        timed_out = True
        os.killpg(process.pid, signal.SIGKILL)
        stdout, stderr = process.communicate()
    return {"exit_code": process.returncode, "timed_out": timed_out,
            "seconds": round(time.monotonic() - start, 3),
            "stdout": stdout, "stderr": stderr}

def case_root(path):
    path.mkdir(parents=True)
    for directory in ("baseline", "a_cwd", "a_lib", "b_cwd", "b_lib"):
        (path / directory).mkdir()
    (path / "a_lib/rpgmr_isolation_real_feature.rb").write_text(
        "::Object.const_set(:RPGMRIsolationRealFeature, 'A')\n")
    (path / "phase.txt").write_text("HOST_SETUP")
    return path.resolve()

def environment(root):
    env = dict(os.environ)
    for key in list(env):
        if key.startswith("RPGMR_ISOLATION_") or key in ("RUBYOPT", "RUBYLIB"):
            del env[key]
    env.update(RPGMR_ISOLATION_ROOT=str(root), RPGMR_ISOLATION_SHARED="BASELINE",
               RPGMR_ISOLATION_KEEP="KEEP")
    return env

def inspect(result):
    checks = dict(re.findall(r"^CHECK (\S+) (PASS|LEAK)$", result["stdout"], re.M))
    result["checks"] = checks
    result["leaks"] = sorted(name for name, status in checks.items() if status == "LEAK")
    result["skips"] = re.findall(r"^SKIP (.+)$", result["stdout"], re.M)
    resource_lines = re.findall(r'^RESOURCE (.+)$', result['stdout'], re.M)
    result['resources'] = [dict(field.split('=',1) for field in line.split()) for line in resource_lines]
    return result

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--adapter", type=Path, help="existing test-host executable with LIB MODE ROOT A B interface")
    parser.add_argument("--cycles", type=int, default=1)
    parser.add_argument("--timeout", type=float, default=8.0)
    parser.add_argument("--variants", nargs="+", default=["ruby18", "ruby19", "ruby30"])
    parser.add_argument("--libraries-json", type=Path, help="override variant -> absolute dylib path mapping")
    parser.add_argument("--cache-dylibs", "--cached-dylibs", type=Path, dest="cache_dylibs", help="flat directory containing VARIANT.dylib; JSON overrides individual entries")
    parser.add_argument("--workdir", type=Path, help="parent directory for receipts/frozen fixtures; default is a new temporary directory")
    parser.add_argument("--modes", nargs="+", default=["isolated-processes", "shared", "new-module"])
    parser.add_argument("--session-cycles", type=int, default=1, help="A->B iterations within a reload process")
    parser.add_argument("--simulator", help="explicit simulator UUID; builds a tiny simulator host and invokes simctl spawn (no UI/app actions)")
    parser.add_argument("--no-thread-dump", action="store_true")
    parser.add_argument("--host-altstack", action="store_true", help="fixture host begins with an enabled owned alternate signal stack")
    parser.add_argument("--native-worker", action="store_true", help="execute all sessions on one joined native worker pthread")
    parser.add_argument("--extended", action="store_true", help="exercise suspended Fiber and available compiled standard extensions")
    parser.add_argument("--extension-features", default='fiber,zlib,stringio,math,encoding', help="extended subset for discriminating a teardown failure")
    parser.add_argument("--hold-seconds", type=int, default=0, help="bounded post-teardown hold for external vmmap (max30s)")
    parser.add_argument("--extra-positive-mode", action="append", default=[], help="prototype mode expected to run A->teardown->B cleanly, e.g. reload")
    args = parser.parse_args()
    if args.cycles < 1 or not 1 <= args.session_cycles <= 100 or not 0.1 <= args.timeout <= 45 or not 0 <= args.hold_seconds <=30:
        parser.error("cycles >=1; 0.1 <= timeout <=45; hold0..30 required")
    workdir=args.workdir.resolve() if args.workdir else Path(tempfile.mkdtemp(prefix='rpgmr-isolation-'))
    workdir.mkdir(parents=True,exist_ok=True)
    run_root = workdir / ("run-" + time.strftime("%Y%m%dT%H%M%S") + "-" + str(os.getpid()))
    run_root.mkdir()
    frozen=run_root/'fixture-sources';frozen.mkdir()
    for name in ('fixture-a.rb','fixture-b.rb','extension-stress.rb','mri-fixture-host.c','run.py'):
        shutil.copy2(HERE/name,frozen/name)
    adapter = args.adapter.resolve() if args.adapter else run_root / "mri-fixture-host"
    if not args.adapter:
        compiler=['clang']
        if args.simulator:
            architecture=platform.machine()
            if architecture not in ('arm64','x86_64'):parser.error('unsupported host architecture '+architecture)
            compiler=['xcrun','--sdk','iphonesimulator','clang','-target',architecture+'-apple-ios17.0-simulator']
        build = execute(compiler+["-Wall", "-Wextra", "-O0", frozen / "mri-fixture-host.c", "-o", adapter],
                        HERE, dict(os.environ), args.timeout)
        (run_root / "build.json").write_text(json.dumps(build, indent=2))
        if build["exit_code"] or build["timed_out"]:
            print("FAIL host build:", build); return 1
    libraries = {"ruby18": "libruby.1.8.7.dylib", "ruby19": "libruby.1.9.1.dylib", "ruby30": "libruby.3.1.dylib"}
    library_paths = {key: WORKSPACE / "BuildArtifacts/MKXP" / key / "mkxp-z.app/Contents/Frameworks" / value for key,value in libraries.items()} if WORKSPACE else {}
    if args.cache_dylibs:
        library_paths.update({key:args.cache_dylibs.resolve()/(key+'.dylib') for key in args.variants})
    if args.libraries_json:
        library_paths.update({key: Path(value).resolve() for key,value in json.loads(args.libraries_json.read_text()).items()})
    records = []
    expected_names = {"String.added_instance", "String.replaced_instance", "String.added_class",
                      "Kernel.added_instance", "Kernel.replaced_instance", "Kernel.added_class",
                      "Object.added_instance", "Object.replaced_instance", "Object.added_class",
                      "String.include", "Object.constant", "String.constant", "Object.include_module",
                      "Object.callback_module", "Object.feature_constant", "global", "finalizer_owner_global",
                      "load_path", "loaded_features.synthetic", "loaded_features.required", "ENV.added",
                      "ENV.replaced", "ENV.deleted", "cwd", "threads.live_owner", "threads.late_callback",
                      "finalizers.late_callback", "signal.USR1", "stdio.stdout", "stdio.stderr"}
    if args.extended:expected_names.add('native.extension_owner')
    for variant in args.variants:
        if variant not in library_paths:
            parser.error("unknown variant " + variant)
        lib = library_paths[variant]
        for cycle in range(args.cycles):
            for mode in args.modes + args.extra_positive_mode:
                root = case_root(run_root / (variant + "-" + mode + "-" + str(cycle)))
                library_sha_before = digest(lib)
                env = environment(root)
                env['RPGMR_ISOLATION_SESSION_CYCLES'] = str(args.session_cycles)
                env['RPGMR_ISOLATION_DUMP_THREADS'] = '0' if args.no_thread_dump else '1'
                env['RPGMR_ISOLATION_HOLD_SECONDS'] = str(args.hold_seconds)
                if args.host_altstack:env['RPGMR_ISOLATION_HOST_ALTSTACK']='1'
                if args.native_worker:env['RPGMR_ISOLATION_NATIVE_WORKER']='1'
                if args.extended:
                    env['RPGMR_ISOLATION_EXTENDED']=str(frozen/'extension-stress.rb')
                    env['RPGMR_ISOLATION_EXTENSION_FEATURES']=args.extension_features
                if args.simulator:
                    env.update({'SIMCTL_CHILD_' + key: value for key,value in list(env.items()) if key.startswith('RPGMR_ISOLATION_')})
                def call(host_mode):
                    command=[adapter, lib, host_mode, root, frozen / "fixture-a.rb", frozen / "fixture-b.rb"]
                    if args.simulator:command=['xcrun','simctl','spawn',args.simulator]+command
                    result = execute(command,
                                     root / "baseline", env, args.timeout)
                    for stream in ('stdout', 'stderr'):
                        redirected = root / ('a-' + stream + '.log')
                        if redirected.exists():
                            result[stream] += '\nREDIRECTED_A_' + stream.upper() + '\n' + redirected.read_text(errors='replace')
                    return inspect(result)
                if mode == "isolated-processes":
                    a = call("single-a"); b = call("single-b")
                else:
                    a = None; b = call(mode)
                events = (root / "events.log").read_text().splitlines() if (root / "events.log").exists() else []
                late = [event for event in events if (event.startswith("A_") and "|B_" in event) or (event.startswith("B_") and "|A_" in event)]
                instrumentation = any(event == "A_AT_EXIT|A_TEARDOWN" for event in events)
                all_checks = expected_names <= set(b["checks"])
                if mode in ["isolated-processes", "reload-host-scope"] + args.extra_positive_mode:
                    good = (b["exit_code"] == 0 and not b["timed_out"] and all_checks and
                            not b["leaks"] and "B_ISOLATED" in b["stdout"] and not late and instrumentation)
                    if a:
                        good = good and a["exit_code"] == 0 and not a["timed_out"] and "A_READY" in a["stdout"]
                    if mode.startswith('reload'):
                        good = good and b['stdout'].count('B_ISOLATED') == args.session_cycles and b['stdout'].count('A_FROM_B_CLEAN=yes') == args.session_cycles+1 and len(re.findall(r'^UNLOAD .*dlclose=0 noLoad=0 rubyImages=0$', b['stdout'], re.M)) == 2*args.session_cycles+1
                        good = good and len(re.findall(r'^HOST_SIGNAL_CONTEXT_GATE stage=after-dispose clean=1 ',b['stdout'],re.M)) == 2*args.session_cycles+1
                elif mode == 'reload-raw':
                    host_leaks = {'ENV.added', 'ENV.replaced', 'ENV.deleted', 'cwd', 'stdio.stdout', 'stdio.stderr'}
                    good = (b['exit_code'] == 4 and not b['timed_out'] and all_checks and
                            host_leaks <= set(b['leaks']) and not late and instrumentation and
                            b['checks'].get('String.replaced_instance') == 'PASS' and
                            b['checks'].get('global') == 'PASS')
                else:
                    discriminating = {"String.replaced_instance", "Kernel.replaced_instance", "Object.replaced_instance",
                                      "global", "load_path", "ENV.added", "cwd", "threads.late_callback", "finalizers.late_callback"}
                    good = (b["exit_code"] == 4 and not b["timed_out"] and all_checks and
                            discriminating <= set(b["leaks"]) and "A_AT_EXIT|B_TEARDOWN" in late)
                behavioral_pass = bool(good)
                if args.native_worker:
                    good=good and ('HOST_NATIVE_WORKER_JOIN clean=1 result='+str(b['exit_code'])+' ') in b['stdout']
                resource_issues = []
                if args.native_worker and 'HOST_NATIVE_WORKER_JOIN clean=0 ' in b['stdout']:
                    resource_issues.append('host native worker join did not restore thread/TLS baseline')
                stable = [sample for sample in b['resources'] if sample['stage'] == 'host-restored']
                if mode == 'reload-host-scope' and stable:
                    first,last=stable[0],stable[-1]
                    for key in ('threads','fds'):
                        if int(last[key]) > int(first[key]):
                            resource_issues.append(key + ' increased ' + first[key] + '->' + last[key])
                    if int(last['tlsAvailable']) < int(first['tlsAvailable']):
                        resource_issues.append('TLS capacity lost ' + first['tlsAvailable'] + '->' + last['tlsAvailable'])
                if 'RESOURCE_GATE' in b['stdout'] and re.search(r'^RESOURCE_GATE .*clean=0 ', b['stdout'],re.M):
                    resource_issues.append('resource gate refused unsafe dlclose before B')
                if re.search(r'^HOST_SIGNAL_CONTEXT_GATE .*clean=0 ',b['stdout'],re.M):
                    resource_issues.append('native main-thread signal context gate refused teardown')
                library_sha_after = digest(lib)
                if library_sha_after != library_sha_before:
                    resource_issues.append('library bytes changed during case; attribution invalid')
                good = good and not resource_issues
                record = {"variant": variant, "mode": mode, "cycle": cycle, "pass": bool(good),
                          "behavioral_pass": behavioral_pass, "resource_issues": resource_issues,
                          "library": str(lib), "library_sha256": library_sha_before, "library_sha256_after": library_sha_after, "a": a, "b": b,
                          "events": events, "late_events": late, "fixture_root": str(root)}
                records.append(record)
                print(("PASS" if good else "FAIL") + " " + variant + " " + mode +
                      " checks=" + str(len(b["checks"])) + " leaks=" + str(len(b["leaks"])) +
                      " lateEvents=" + str(len(late)) + " exit=" + str(b["exit_code"]), flush=True)
    artifacts={'adapter':{'path':str(adapter),'sha256':digest(adapter)}}
    known_payload={'sim-adapter.sh':'mri-fixture-host-sim','sim-signal-negative-adapter.sh':'mri-fixture-host-signal-negative-sim'}
    if adapter.name in known_payload:
        payload=adapter.parent/known_payload[adapter.name]
        artifacts['adapter_payload']={'path':str(payload),'sha256':digest(payload)}
    receipt = {"fixtures": {p.name: digest(p) for p in frozen.iterdir()},
               "adapter": str(adapter), "artifacts":artifacts,"timeout_seconds": args.timeout,
               "options":{key:str(value) if isinstance(value,Path) else value for key,value in vars(args).items()},"records": records}
    (run_root / "receipt.json").write_text(json.dumps(receipt, indent=2))
    print("Evidence:", run_root / "receipt.json")
    return 0 if all(record["pass"] for record in records) else 1

if __name__ == "__main__":
    raise SystemExit(main())
