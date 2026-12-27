#!/usr/bin/env python3
"""Bounded macOS children: real prefixed stdio prototype, no interposition."""
import argparse, datetime, hashlib, json, os, platform, shutil, signal, subprocess, time
from pathlib import Path
HERE = Path(__file__).resolve().parent
CASES = ['streams', 'aliases', 'close', 'reopen-dup2', 'flush-all', 'dup-floor', 'flags-offset', 'select-poll', 'cycles', 'init-failure', 'concurrent-close-reopen', 'concurrent-reopen']
def sha(path): return hashlib.sha256(path.read_bytes()).hexdigest()
def call(argv, stem, env=None):
    start = time.monotonic(); childenv = {'PATH':'/usr/bin:/bin:/usr/sbin:/sbin'}; childenv.update(env or {})
    proc = subprocess.Popen(list(map(str, argv)), stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=childenv, start_new_session=True)
    timed = False
    try: stdout, stderr = proc.communicate(timeout=15)
    except subprocess.TimeoutExpired:
        timed = True; os.killpg(proc.pid, signal.SIGKILL); stdout, stderr = proc.communicate()
    stem.with_suffix('.stdout.txt').write_bytes(stdout); stem.with_suffix('.stderr.txt').write_bytes(stderr)
    return {'argv':list(map(str, argv)), 'exitCode':proc.returncode, 'timedOut':timed, 'seconds':round(time.monotonic()-start,3), 'stdout':str(stem.with_suffix('.stdout.txt')), 'stderr':str(stem.with_suffix('.stderr.txt'))}
def main():
    ap = argparse.ArgumentParser(description=__doc__); ap.add_argument('--output', type=Path, required=True); args = ap.parse_args()
    if platform.system() != 'Darwin': ap.error('Darwin prototype only')
    out = args.output.resolve()
    if out.exists(): ap.error('New output directory required')
    out.mkdir(parents=True); frozen = out/'frozen'; inputs = {}
    for source, rel in [(HERE/'host.c', 'tests/stdio-native/host.c'), (Path(__file__), 'tests/stdio-native/run.py'), (HERE/'README.md', 'tests/stdio-native/README.md'), (HERE.parent.parent/'session-stdio.h', 'session-stdio.h'), (HERE.parent.parent/'session-stdio.c', 'session-stdio.c')]:
        dest = frozen/rel; dest.parent.mkdir(parents=True, exist_ok=True); shutil.copy2(source, dest)
        inputs[str(source.resolve())] = {'beforeSHA256':sha(source), 'frozen':str(dest), 'frozenSHA256':sha(dest)}
        if sha(source) != sha(dest): raise RuntimeError('Frozen copy mismatch')
        dest.chmod(dest.stat().st_mode & ~0o222)
    builds = []; records = []
    modes = [('plain', [], {}), ('asan-ubsan', ['-fsanitize=address,undefined'], {'ASAN_OPTIONS':'detect_leaks=0:halt_on_error=1','UBSAN_OPTIONS':'halt_on_error=1:print_stacktrace=1'}), ('tsan', ['-fsanitize=thread'], {'TSAN_OPTIONS':'halt_on_error=1'})]
    for mode, flags, env in modes:
        binary = out/('host-'+mode)
        build = call(['xcrun','clang','-std=gnu11','-g','-O1','-fno-omit-frame-pointer','-Wall','-Wextra','-pthread']+flags+[frozen/'tests/stdio-native/host.c','-o',binary], out/('build-'+mode)); build['mode']=mode; builds.append(build)
        if build['exitCode'] or build['timedOut']: continue
        build['binarySHA256'] = sha(binary)
        for case in CASES:
            private = out/'children'/mode/case; private.mkdir(parents=True)
            record = call([binary, case, private], out/(mode+'-'+case), env)
            text = Path(record['stdout']).read_text(errors='replace'); err = Path(record['stderr']).read_text(errors='replace')
            record.update(mode=mode, case=case, pass_=record['exitCode']==0 and not record['timedOut'] and ('STDIO_CASE '+case+' PASS ') in text and not any(token in err for token in ['ERROR: AddressSanitizer','runtime error:','WARNING: ThreadSanitizer']))
            records.append(record); print(mode+' '+case+' '+('PASS' if record['pass_'] else 'FAIL'), flush=True)
    for source, record in inputs.items():
        record.update(afterSHA256=sha(Path(source)), frozenAfterSHA256=sha(Path(record['frozen'])))
        record['unchanged'] = record['afterSHA256']==record['beforeSHA256'] and record['frozenAfterSHA256']==record['frozenSHA256']
    good = len(records)==len(CASES)*len(modes) and all(r['pass_'] for r in records) and all(b['exitCode']==0 and not b['timedOut'] for b in builds) and all(i['unchanged'] for i in inputs.values())
    receipt = {'status':'pass' if good else 'fail','createdUTC':datetime.datetime.now(datetime.timezone.utc).isoformat(),'scope':'Prefixed module only, compiled into independent macOS CLI children; no MRI/VM/sim/app/game/device','inputs':inputs,'builds':builds,'records':records,'limits':['Real module included in same TU; activeBorrows observed under descriptorLock for deterministic blocked-read admission, no timing sleeps','Each child stdout/input/error redirected to its own files before module init; separate reporter preserves logs','No arbitrary FD sandbox claim; fd>=3 operations follow existing module contract','ASan/UBSan/TSan instrument fixture and module; precompiled libc funopen/stdio/allocator internals are outside sanitizer visibility','LeakSanitizer disabled on macOS; FD counts and sanitizer results do not prove complete memory leak freedom','Destroy tested concurrent only while a known borrower remains; contract still requires no new users at final successful destroy']}
    (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n'); print('Receipt '+str(out/'receipt.json')); return 0 if good else 1
if __name__ == '__main__': raise SystemExit(main())
