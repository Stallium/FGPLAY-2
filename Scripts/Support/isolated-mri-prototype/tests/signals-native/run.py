#!/usr/bin/env python3
"""Experimental permanent signal broker, independent macOS CLI children only."""
import argparse, datetime, hashlib, json, os, platform, shutil, signal, subprocess, time
from pathlib import Path
HERE = Path(__file__).resolve().parent
PLAIN = ['preinstall','conflict','active-timer','stable-install','self-routing','worker-routing','worker-destructor','cycles','longjmp-raise','longjmp-wake-self','explicit-fatal-raises','ownership-changed']
SAFE = ['preinstall','conflict','sanitizer-policy']
def sha(path): return hashlib.sha256(path.read_bytes()).hexdigest()
def call(argv, stem, env=None):
    start=time.monotonic(); childenv={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin'};childenv.update(env or {})
    p=subprocess.Popen(list(map(str,argv)),stdout=subprocess.PIPE,stderr=subprocess.PIPE,env=childenv,start_new_session=True)
    timed=False
    try: stdout,stderr=p.communicate(timeout=15)
    except subprocess.TimeoutExpired:
        timed=True;os.killpg(p.pid,signal.SIGKILL);stdout,stderr=p.communicate()
    stem.with_suffix('.stdout.txt').write_bytes(stdout);stem.with_suffix('.stderr.txt').write_bytes(stderr)
    return {'argv':list(map(str,argv)),'exitCode':p.returncode,'timedOut':timed,'seconds':round(time.monotonic()-start,3),'stdout':str(stem.with_suffix('.stdout.txt')),'stderr':str(stem.with_suffix('.stderr.txt'))}
def main():
    ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--output',type=Path,required=True);ap.add_argument('--module-root',type=Path,default=HERE.parent.parent/'app');ap.add_argument('--cases',nargs='+',choices=PLAIN+['sanitizer-policy']);ap.add_argument('--modes',nargs='+',choices=['plain','asan-ubsan','tsan'],default=['plain','asan-ubsan','tsan']);args=ap.parse_args()
    if platform.system()!='Darwin':ap.error('Darwin prototype only')
    if args.cases and any(m!='plain' for m in args.modes) and not set(args.cases)<=set(SAFE):ap.error('Signal action cases restricted to plain; sanitizer handlers never disabled')
    out=args.output.resolve()
    if out.exists():ap.error('Output must be new')
    out.mkdir(parents=True);frozen=out/'frozen';inputs={}
    for source,rel in [(HERE/'host.c','tests/signals-native/host.c'),(Path(__file__),'tests/signals-native/run.py'),(HERE/'README.md','tests/signals-native/README.md'),(args.module_root/'session-signal-broker.h','app/session-signal-broker.h'),(args.module_root/'session-signal-broker.c','app/session-signal-broker.c')]:
        source=source.resolve();dest=frozen/rel;dest.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(source,dest)
        inputs[str(source)]={'beforeSHA256':sha(source),'frozen':str(dest),'frozenSHA256':sha(dest)}
        if sha(source)!=sha(dest):raise RuntimeError('Frozen copy mismatch')
        dest.chmod(dest.stat().st_mode & ~0o222)
    modes={'plain':([],{}),'asan-ubsan':(['-fsanitize=address,undefined'],{'ASAN_OPTIONS':'detect_leaks=0:halt_on_error=1','UBSAN_OPTIONS':'halt_on_error=1:print_stacktrace=1'}),'tsan':(['-fsanitize=thread'],{'TSAN_OPTIONS':'halt_on_error=1'})}
    builds=[];records=[];expected=0
    for mode in args.modes:
        flags,env=modes[mode];binary=out/('host-'+mode)
        build=call(['xcrun','clang','-std=gnu11','-g','-O1','-fno-omit-frame-pointer','-Wall','-Wextra','-pthread']+flags+[frozen/'tests/signals-native/host.c',frozen/'app/session-signal-broker.c','-o',binary],out/('build-'+mode));build['mode']=mode;builds.append(build)
        cases=args.cases or (PLAIN if mode=='plain' else SAFE);expected+=len(cases)
        if build['exitCode'] or build['timedOut']:continue
        build['binarySHA256']=sha(binary)
        for case in cases:
            record=call([binary,case],out/(mode+'-'+case),env);text=Path(record['stdout']).read_text(errors='replace');err=Path(record['stderr']).read_text(errors='replace')
            record.update(mode=mode,case=case,pass_=record['exitCode']==0 and not record['timedOut'] and ('SIGNAL_CASE '+case+' PASS ') in text and not any(t in err for t in ['ERROR: AddressSanitizer','runtime error:','WARNING: ThreadSanitizer']))
            records.append(record);print(mode+' '+case+' '+('PASS' if record['pass_'] else 'FAIL'),flush=True)
    for path,r in inputs.items():
        r.update(afterSHA256=sha(Path(path)),frozenAfterSHA256=sha(Path(r['frozen'])));r['unchanged']=r['beforeSHA256']==r['afterSHA256'] and r['frozenSHA256']==r['frozenAfterSHA256']
    good=len(records)==expected and all(r['pass_'] for r in records) and all(b['exitCode']==0 and not b['timedOut'] for b in builds) and all(r['unchanged'] for r in inputs.values())
    receipt={'status':'pass' if good else 'fail','createdUTC':datetime.datetime.now(datetime.timezone.utc).isoformat(),'scope':'Pure macOS CLI, permanent-host experimental broker only, no MRI/VM/sim/app/game/device','moduleRoot':str(args.module_root.resolve()),'inputs':inputs,'builds':builds,'records':records,'fatalDefaultTest':'Omitted to avoid crash UI/core reports; only explicit recoverable raise(BUS/SEGV/ILL) on leased thread','limits':['Exclusive startup ownership contract; no compare-and-swap guarantee against external sigaction writes','Callbacks only lock-free C11 atomic operations; longjmp callback additionally uses siglongjmp, no broker APIs','Signal delivery/functional actions tested plain; sanitizers restricted to compatible startup/error/rejection cases and left enabled','Permanent TLS key allowed once at installation; 100-session cycle compares available TLS capacity after installation','Lease count is not a complete VM/unload or native-fault recovery gate','No recovery from actual memory fault, no unhandled fatal signal delivery','Each child externally stopped within15s; timeout failures remain failures']}
    (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print('Receipt '+str(out/'receipt.json'));return 0 if good else 1
if __name__=='__main__':raise SystemExit(main())
