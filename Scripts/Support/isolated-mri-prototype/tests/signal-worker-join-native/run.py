#!/usr/bin/env python3
"""Directed real-domain pthread registry/join; Mac children only, no MRI/simulator/app."""
import argparse, hashlib, json, os, shutil, signal, subprocess, time
from pathlib import Path
HERE = Path(__file__).resolve().parent
MODULE = HERE.parent.parent
PINS = {'session-signal-domain.c': '4f26d8302c01ca2f1dbeb7642375cd7be96d160ff2ef0a5bdae5a65220190783',
        'session-signal-domain.h': '29a1cf0017aa728a1f1b8c393ed276899df7df355279b475c13352601e56f096'}
CASES = ['returned-unjoined', 'tls-destructor-blocked', 'successful-join-context',
         'foreign-join', 'failed-bind-joined', 'returned-pending-finish']
def sha(path): return hashlib.sha256(path.read_bytes()).hexdigest()
def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--output', type=Path, required=True)
    a = ap.parse_args(); out = a.output.resolve()
    if out.exists(): ap.error('New evidence directory required')
    for name, digest in PINS.items():
        if sha(MODULE/name) != digest: ap.error('Root accepted pin mismatch: '+name)
    out.mkdir(parents=True); frozen = out/'frozen'; inputs = {}; records = []; failure = None
    names = ['session-signal-domain.c', 'session-signal-domain.h', 'session-signal-actions.c',
             'session-signal-actions.h', 'session-signal-dispatch.c', 'session-signal-dispatch.h',
             'session-signal-mask.c', 'app/session-signal-broker.c', 'app/session-signal-broker.h']
    for source, relative in [(MODULE/n, n) for n in names]+[(HERE/n, 'tests/'+n) for n in ['host.c','caller.c','run.py','EXPECTATIONS.md']]:
        source = source.resolve(); target = frozen/relative; target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source,target); target.chmod(target.stat().st_mode & ~0o222)
        inputs[str(source)] = {'before':sha(source),'frozen':str(target),'frozenSHA256':sha(target)}
    def call(command, name, timeout=30, env=None):
        started = time.monotonic(); environment = {'PATH':'/usr/bin:/bin:/usr/sbin:/sbin'}; environment.update(env or {})
        process = subprocess.Popen(list(map(str,command)),stdout=subprocess.PIPE,stderr=subprocess.PIPE,env=environment,start_new_session=True)
        timed = False
        try: stdout,stderr = process.communicate(timeout=timeout)
        except subprocess.TimeoutExpired:
            timed = True; os.killpg(process.pid,signal.SIGKILL); stdout,stderr = process.communicate()
        op=out/(name+'.stdout.txt'); ep=out/(name+'.stderr.txt');op.write_bytes(stdout);ep.write_bytes(stderr)
        return {'command':list(map(str,command)),'exitCode':process.returncode,'timeout':timed,
                'elapsed':round(time.monotonic()-started,3),'stdout':str(op),'stderr':str(ep)}
    def required(record):
        records.append(record)
        if not record['pass']: raise RuntimeError('First failure: '+record.get('name',record.get('kind','unknown')))
    flags = ['-std=gnu11','-O1','-g','-Wall','-Wextra','-Werror','-pthread','-fno-omit-frame-pointer']
    includes = ['-I'+str(frozen)]
    core = [frozen/n for n in ['session-signal-domain.c','session-signal-actions.c','session-signal-dispatch.c','session-signal-mask.c']]
    try:
        for sdk,target in [('macosx','arm64-apple-macosx14.0'),('iphoneos','arm64-apple-ios18.0'),('iphonesimulator','arm64-apple-ios18.0-simulator')]:
            sdkpath = subprocess.check_output(['xcrun','--sdk',sdk,'--show-sdk-path'],text=True).strip()
            for source in core+[frozen/'app/session-signal-broker.c']:
                obj=out/(sdk+'-'+source.stem+'.o');name='compile-'+obj.stem
                r=call(['xcrun','clang','-target',target,'-isysroot',sdkpath]+flags+includes+['-c',source,'-o',obj],name)
                r.update(kind='compile-only',name=name,pass_=r['exitCode']==0 and not r['timeout']);r['pass']=r.pop('pass_')
                if r['pass']:r['objectSHA256']=sha(obj)
                required(r)
        for mode,san,environment,seam in [('plain',[],{},'real-broker'),('asan-ubsan',['-fsanitize=address,undefined','-fno-sanitize-recover=all'],{'ASAN_OPTIONS':'detect_leaks=0:halt_on_error=1','UBSAN_OPTIONS':'halt_on_error=1'},'fixture-tls')]:
            image=out/(mode+'-domain.dylib');host=out/(mode+'-host')
            for name,command,binary in [('build-'+mode+'-image',['xcrun','clang']+flags+san+includes+['-fvisibility=hidden','-dynamiclib']+core+[frozen/'tests/caller.c','-o',image],image),
                                        ('build-'+mode+'-host',['xcrun','clang']+flags+san+includes+[frozen/'tests/host.c',frozen/'app/session-signal-broker.c','-o',host],host)]:
                r=call(command,name);r.update(kind='build',name=name,mode=mode,pass_=r['exitCode']==0 and not r['timeout']);r['pass']=r.pop('pass_')
                if r['pass']:r['binarySHA256']=sha(binary)
                required(r)
            for operation in ['-exports','-imports']:
                name=mode+'-image'+operation;r=call(['xcrun','dyld_info',operation,image],name);text=Path(r['stdout']).read_text()
                symbols={line.split()[-1] for line in text.splitlines() if line.split()}
                r.update(kind='link-proof',name=name,mode=mode,pass_=r['exitCode']==0 and not r['timeout'] and not {'_pthread_create','_pthread_join'} & symbols);r['pass']=r.pop('pass_')
                required(r)
            r=call(['xcrun','nm','-m',image],mode+'-image-symbols');text=Path(r['stdout']).read_text()
            r.update(kind='local-definition-proof',name=mode+'-local-pthreads',pass_=r['exitCode']==0 and all(any(symbol in line and 'non-external' in line and '(undefined)' not in line for line in text.splitlines()) for symbol in ['_pthread_create','_pthread_join']));r['pass']=r.pop('pass_');required(r)
            for case in CASES:
                name=mode+'-'+case;r=call([host,image,case,seam],name,15,environment);stdout=Path(r['stdout']).read_text();stderr=Path(r['stderr']).read_text()
                r.update(kind='case',name=name,mode=mode,case=case,hostSeam=seam,pass_=r['exitCode']==0 and not r['timeout'] and 'JOIN_CASE '+case+' PASS' in stdout and not any(s in stderr for s in ['ERROR: AddressSanitizer','runtime error:']));r['pass']=r.pop('pass_');required(r)
                print(mode+' '+case+' PASS',flush=True)
    except Exception as error: failure=repr(error)
    for path,pin in inputs.items():
        pin['after']=sha(Path(path));pin['frozenAfter']=sha(Path(pin['frozen']));pin['unchanged']=pin['before']==pin['after']==pin['frozenSHA256']==pin['frozenAfter']
    passed=not failure and all(r['pass'] for r in records) and sum(r['kind']=='case' for r in records)==12 and all(r['unchanged'] for r in inputs.values())
    receipt={'status':'pass' if passed else 'fail','scope':__doc__,'failure':failure,'inputs':inputs,'records':records,
             'limits':['Plain six cases use permanent REAL broker; no signal delivered',
                       'ASan/UBSan functional cases use HOST fixture lease table/TLS and no broker install/handlers/signals; REAL domain/actions/dispatch/mask code unchanged',
                       'ASan detect_leaks disabled: no zero-allocation leak claim; FD and joins/TLS gates explicit',
                       'Finish active-state refusal does not discriminate unreachable post-disarm pending branch',
                       'Only image native join retires record; host joins only host supervisor/joiner/foreign threads',
                       'No MRI/app/game/simulator/device, no performance or fault recovery acceptance',
                       'iPhoneOS/simulator objects compile-only, no execution']}
    (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print(out/'receipt.json');return 0 if passed else 1
if __name__=='__main__':raise SystemExit(main())
