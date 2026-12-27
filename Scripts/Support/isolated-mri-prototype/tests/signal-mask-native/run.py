#!/usr/bin/env python3
import argparse,datetime,hashlib,json,os,platform,shutil,signal,subprocess,time
from pathlib import Path
HERE=Path(__file__).resolve().parent

def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def call(argv,stem,env=None):
    actual={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin'};actual.update(env or {})
    start=time.monotonic();p=subprocess.Popen(list(map(str,argv)),stdout=subprocess.PIPE,stderr=subprocess.PIPE,env=actual,start_new_session=True);timed=False
    try:stdout,stderr=p.communicate(timeout=30)
    except subprocess.TimeoutExpired:timed=True;os.killpg(p.pid,signal.SIGKILL);stdout,stderr=p.communicate()
    a=Path(str(stem)+'.stdout.txt');b=Path(str(stem)+'.stderr.txt');a.write_bytes(stdout);b.write_bytes(stderr)
    return {'argv':list(map(str,argv)),'exitCode':p.returncode,'timedOut':timed,'seconds':round(time.monotonic()-start,3),'stdout':str(a),'stderr':str(b)}
def main():
    ap=argparse.ArgumentParser();ap.add_argument('--output',type=Path,required=True);args=ap.parse_args()
    if platform.system()!='Darwin' or platform.machine()!='arm64':ap.error('Darwin arm64 only')
    out=args.output.resolve()
    if out.exists():ap.error('New output directory required')
    out.mkdir(parents=True);frozen=out/'frozen';frozen.mkdir();inputs={}
    sources=[HERE/'host.c',HERE/'caller.c',HERE/'README.md',Path(__file__),HERE.parent.parent/'session-signal-mask.c']
    for src in sources:
        dst=frozen/src.name;shutil.copy2(src,dst);dst.chmod(dst.stat().st_mode&~0o222)
        inputs[str(src)]={'beforeSHA256':sha(src),'frozenPath':str(dst),'frozenSHA256':sha(dst)}
        if sha(src)!=sha(dst):raise RuntimeError('Freeze mismatch')
    builds=[];records=[];proof={}
    modes=[('plain',[],{}),('asan-ubsan',['-fsanitize=address,undefined'],{'ASAN_OPTIONS':'detect_leaks=0:halt_on_error=1','UBSAN_OPTIONS':'halt_on_error=1:print_stacktrace=1'}),('tsan',['-fsanitize=thread'],{'TSAN_OPTIONS':'halt_on_error=1'})]
    for mode,flags,env in modes:
        dest=out/mode;dest.mkdir()
        base=['xcrun','clang','-arch','arm64','-std=gnu11','-O2','-g','-Wall','-Wextra','-Werror','-pthread','-fno-omit-frame-pointer']+flags
        cmds=[base+['-fvisibility=hidden','-c',frozen/'caller.c','-o',dest/'caller.o'],base+['-fvisibility=hidden','-c',frozen/'session-signal-mask.c','-o',dest/'module.o'],base+['-dynamiclib',dest/'caller.o',dest/'module.o','-o',dest/'private.dylib'],base+['-dynamiclib',dest/'caller.o','-o',dest/'libc.dylib'],base+[frozen/'host.c','-o',dest/'host']]
        okay=True
        for i,cmd in enumerate(cmds):
            b=call(cmd,dest/f'build-{i}');b['mode']=mode;builds.append(b)
            if b['exitCode'] or b['timedOut']:okay=False;break
        if not okay:continue
        if mode=='plain':
            for label,argv in [('exports',['xcrun','nm','-gU',dest/'private.dylib']),('imports',['xcrun','nm','-u',dest/'private.dylib']),('symbols',['xcrun','nm','-m',dest/'private.dylib']),('caller-imports',['xcrun','nm','-u',dest/'caller.o']),('disassembly',['xcrun','llvm-objdump','--macho','--disassemble',dest/'private.dylib'])]:
                b=call(argv,dest/label);builds.append(b);proof[label]=Path(b['stdout']).read_text()
            imported=set(proof['imports'].split());allowed={'_pthread_sigmask','___error','dyld_stub_binder'}
            proof['onlyPthreadAndErrno']=bool(imported)&(imported<=allowed) and {'_pthread_sigmask','___error'}<=imported
            proof['hiddenNotExported']='_sigprocmask' not in proof['exports'] and '_fixture_mask_call' in proof['exports'] and '_sigprocmask' in proof['symbols']
            proof['separateCallerBoundLocal']='_sigprocmask' in proof['caller-imports'] and '_sigprocmask' not in proof['imports'] and '_sigprocmask' in proof['disassembly']
        for case,name in [('private-positive','private.dylib'),('libc-negative','libc.dylib')]:
            r=call([dest/'host',dest/name,case],dest/case,env);text=Path(r['stdout']).read_text(errors='replace');err=Path(r['stderr']).read_text(errors='replace')
            r.update(mode=mode,case=case,pass_=r['exitCode']==0 and not r['timedOut'] and f'MASK_CASE {case} PASS ' in text and not any(x in err for x in ['ERROR: AddressSanitizer','runtime error:','WARNING: ThreadSanitizer']),binarySHA256=sha(dest/'host'),dylibSHA256=sha(dest/name));records.append(r);print(mode+' '+case+' '+('PASS' if r['pass_'] else 'FAIL'),flush=True)
    for src,r in inputs.items():r.update(afterSHA256=sha(Path(src)),frozenAfterSHA256=sha(Path(r['frozenPath'])));r['unchanged']=r['beforeSHA256']==r['afterSHA256']==r['frozenSHA256']==r['frozenAfterSHA256']
    symbol_ok=all(proof.get(k,False) for k in ['onlyPthreadAndErrno','hiddenNotExported','separateCallerBoundLocal'])
    good=len(records)==6 and all(r['pass_'] for r in records) and all(b['exitCode']==0 and not b['timedOut'] for b in builds) and all(r['unchanged'] for r in inputs.values()) and symbol_ok
    receipt={'status':'pass' if good else 'fail','timeUTC':datetime.datetime.now(datetime.timezone.utc).isoformat(),'scope':'Standalone native C macOS child processes only; no MRI/apps/sim/games/devices','inputs':inputs,'symbolProof':proof,'builds':builds,'records':records,'limits':['No physical signal delivery, callbacks or siglongjmp','Hidden wrapper cannot intercept libc internal calls','Precompiled libc/kernel paths not instrumented by sanitizers','Negative control intentionally changes masks in its own child and restores them','LeakSanitizer disabled on macOS']}
    (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print('Receipt '+str(out/'receipt.json'));return 0 if good else 1
if __name__=='__main__':raise SystemExit(main())
