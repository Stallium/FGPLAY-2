#!/usr/bin/env python3
"""Private action storage, not routing or libc interposition; ARM64 Darwin only."""
import argparse,datetime,hashlib,json,os,platform,shutil,signal,subprocess,time
from pathlib import Path
HERE=Path(__file__).resolve().parent
CASES=['defaults','validation','oldaction-selfalias','mask-normalization','coherence','one-shot','handler-reentry','handler-longjmp']
def sha(path):return hashlib.sha256(path.read_bytes()).hexdigest()
def call(argv,stem,env=None):
    start=time.monotonic();childenv={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin'};childenv.update(env or {})
    p=subprocess.Popen(list(map(str,argv)),stdout=subprocess.PIPE,stderr=subprocess.PIPE,env=childenv,start_new_session=True);timed=False
    try:stdout,stderr=p.communicate(timeout=15)
    except subprocess.TimeoutExpired:timed=True;os.killpg(p.pid,signal.SIGKILL);stdout,stderr=p.communicate()
    stem.with_suffix('.stdout.txt').write_bytes(stdout);stem.with_suffix('.stderr.txt').write_bytes(stderr)
    return {'argv':list(map(str,argv)),'exitCode':p.returncode,'timedOut':timed,'seconds':round(time.monotonic()-start,3),'stdout':str(stem.with_suffix('.stdout.txt')),'stderr':str(stem.with_suffix('.stderr.txt'))}
def main():
    ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--output',type=Path,required=True);ap.add_argument('--module-root',type=Path,default=HERE.parent.parent);args=ap.parse_args()
    if platform.system()!='Darwin' or platform.machine()!='arm64':ap.error('Darwin ARM64 source and lockfree atomic128 required')
    out=args.output.resolve()
    if out.exists():ap.error('Output must be new')
    out.mkdir(parents=True);frozen=out/'frozen';inputs={}
    for source,rel in [(HERE/'host.c','tests/signal-actions-native/host.c'),(HERE/'oracle.c','tests/signal-actions-native/oracle.c'),(Path(__file__),'tests/signal-actions-native/run.py'),(HERE/'README.md','tests/signal-actions-native/README.md'),(args.module_root/'session-signal-actions.c','session-signal-actions.c'),(args.module_root/'session-signal-actions.h','session-signal-actions.h')]:
        source=source.resolve();dest=frozen/rel;dest.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(source,dest);inputs[str(source)]={'beforeSHA256':sha(source),'frozen':str(dest),'frozenSHA256':sha(dest)}
        if sha(source)!=sha(dest):raise RuntimeError('Copy mismatch')
        dest.chmod(dest.stat().st_mode & ~0o222)
    builds=[];records=[]
    modes=[('plain',[],{}),('asan-ubsan',['-fsanitize=address,undefined'],{'ASAN_OPTIONS':'detect_leaks=0:halt_on_error=1','UBSAN_OPTIONS':'halt_on_error=1:print_stacktrace=1'}),('tsan',['-fsanitize=thread'],{'TSAN_OPTIONS':'halt_on_error=1'})]
    for mode,flags,env in modes:
        binary=out/('host-'+mode)
        b=call(['xcrun','clang','-std=gnu11','-O1','-g','-Wall','-Wextra','-Werror','-pthread','-fno-omit-frame-pointer']+flags+[frozen/'tests/signal-actions-native/host.c','-o',binary],out/('build-'+mode));b['mode']=mode;builds.append(b)
        if b['exitCode'] or b['timedOut']:continue
        b['binarySHA256']=sha(binary)
        for case in CASES:
            r=call([binary,case],out/(mode+'-'+case),env);text=Path(r['stdout']).read_text(errors='replace');err=Path(r['stderr']).read_text(errors='replace');r.update(mode=mode,case=case,pass_=r['exitCode']==0 and not r['timedOut'] and ('ACTION_CASE '+case+' PASS ') in text and 'runtimeLockFree=1' in text and not any(t in err for t in ['ERROR: AddressSanitizer','runtime error:','WARNING: ThreadSanitizer']));records.append(r);print(mode+' '+case+' '+('PASS' if r['pass_'] else 'FAIL'),flush=True)
    for path,r in inputs.items():r.update(afterSHA256=sha(Path(path)),frozenAfterSHA256=sha(Path(r['frozen'])));r['unchanged']=r['beforeSHA256']==r['afterSHA256'] and r['frozenSHA256']==r['frozenAfterSHA256']
    good=len(records)==len(CASES)*3 and all(r['pass_'] for r in records) and all(b['exitCode']==0 and not b['timedOut'] for b in builds) and all(r['unchanged'] for r in inputs.values())
    receipt={'status':'pass' if good else 'fail','createdUTC':datetime.datetime.now(datetime.timezone.utc).isoformat(),'scope':'Image-owned action storage only; no interposition, routing, dispatch integration, MRI/VM/sim/app/game/device','inputs':inputs,'builds':builds,'records':records,'limits':['initialize/reset only before threads/signals use table','Real module included in same TU only for actual atomic128 alignment/runtime-lockfree checks; semantics use prefixed public APIs','Synthetic native handler USR1 queries/modifies table USR2 on interrupted writer thread; all kernel dispositions restored and compared','No native memory faults/fatal-default delivery','SA flags are stored, not emulated; no syscall restart or alternate-stack behavior proven','Sanitizers instrument fixture/module, not all precompiled libSystem internals; no sanitizer handlers disabled','Atomic hardware/import proof applies to separate optimized uninstrumented object receipt; instrumented binaries legitimately import sanitizer runtimes','Each child timeout15s; FD preservation is not a complete heap leak proof']}
    (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print('Receipt '+str(out/'receipt.json'));return 0 if good else 1
if __name__=='__main__':raise SystemExit(main())
