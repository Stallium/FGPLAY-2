#!/usr/bin/env python3
"""Real image-local domain, separate caller, permanent CLI broker; no MRI/app."""
import argparse,hashlib,json,os,shutil,signal,subprocess,time
from pathlib import Path
HERE=Path(__file__).resolve().parent;MODULE=HERE.parent.parent
CASES=['setup-unowned','live-worker','fast-worker','failure-seams','self-longjmp','create-boundary-longjmp','pipe-owner','custom-owned-disarm','prior-ignored-host','custom-prior-reject']
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def main():
    ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--output',type=Path,required=True);a=ap.parse_args();out=a.output.resolve()
    if out.exists():ap.error('New output required')
    out.mkdir(parents=True);frozen=out/'frozen';inputs={};records=[]
    sourceNames=['session-signal-domain.c','session-signal-domain.h','session-signal-actions.c','session-signal-actions.h','session-signal-dispatch.c','session-signal-dispatch.h','session-signal-mask.c','app/session-signal-broker.c','app/session-signal-broker.h']
    for source,relative in [(MODULE/name,name) for name in sourceNames]+[(HERE/name,'tests/signal-domain-native/'+name) for name in ['host.c','caller.c','common.h','run.py']]:
        source=source.resolve();dest=frozen/relative;dest.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(source,dest);dest.chmod(dest.stat().st_mode&~0o222);inputs[str(source)]={'beforeSHA256':sha(source),'frozen':str(dest),'frozenSHA256':sha(dest)};assert sha(source)==sha(dest)
    def call(argv,name,env=None):
        start=time.monotonic();e={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin'};e.update(env or {});p=subprocess.Popen(list(map(str,argv)),stdout=subprocess.PIPE,stderr=subprocess.PIPE,env=e,start_new_session=True);timed=False
        try:stdout,stderr=p.communicate(timeout=15)
        except subprocess.TimeoutExpired:timed=True;os.killpg(p.pid,signal.SIGKILL);stdout,stderr=p.communicate()
        o=out/(name+'.stdout.txt');err=out/(name+'.stderr.txt');o.write_bytes(stdout);err.write_bytes(stderr)
        return {'command':list(map(str,argv)),'exitCode':p.returncode,'timedOut':timed,'seconds':round(time.monotonic()-start,3),'stdout':str(o),'stderr':str(err)}
    core=[frozen/name for name in ['session-signal-domain.c','session-signal-actions.c','session-signal-dispatch.c','session-signal-mask.c']]
    includes=['-I'+str(frozen),'-I'+str(frozen/'tests/signal-domain-native')];flags=['-std=gnu11','-O2','-g','-Wall','-Wextra','-Werror','-pthread']
    for sdk,target in [('macosx','arm64-apple-macosx14.0'),('iphoneos','arm64-apple-ios18.0'),('iphonesimulator','arm64-apple-ios18.0-simulator')]:
        sdkpath=subprocess.check_output(['xcrun','--sdk',sdk,'--show-sdk-path'],text=True).strip()
        for source in core+[frozen/'app/session-signal-broker.c']:
            obj=out/(sdk+'-'+source.stem+'.o');r=call(['xcrun','clang','-target',target,'-isysroot',sdkpath]+flags+includes+['-c',source,'-o',obj],'compile-'+obj.stem);r.update(kind='compile-only',pass_=r['exitCode']==0 and not r['timedOut']);
            if r['pass_']:r['objectSHA256']=sha(obj)
            records.append(r)
    if not all(r['pass_'] for r in records):print('Object compilation failure; preserving receipt without running children')
    else:
      for mode,sanitize,env in [('plain',[],{}),('asan-ubsan',['-fsanitize=address,undefined'],{'ASAN_OPTIONS':'detect_leaks=0:halt_on_error=1','UBSAN_OPTIONS':'halt_on_error=1'}),('tsan',['-fsanitize=thread'],{'TSAN_OPTIONS':'halt_on_error=1'})]:
        image=out/(mode+'-domain.dylib');host=out/(mode+'-host');imageArgs=['xcrun','clang']+flags+sanitize+includes+['-fvisibility=hidden','-dynamiclib']+core+[frozen/'tests/signal-domain-native/caller.c','-o',image]
        b=call(imageArgs,'build-'+mode+'-image');b.update(kind='image-build',mode=mode,pass_=b['exitCode']==0 and not b['timedOut']);records.append(b)
        h=call(['xcrun','clang']+flags+sanitize+includes+[frozen/'tests/signal-domain-native/host.c',frozen/'app/session-signal-broker.c','-o',host],'build-'+mode+'-host');h.update(kind='host-build',mode=mode,pass_=h['exitCode']==0 and not h['timedOut']);records.append(h)
        if not b['pass_'] or not h['pass_']:continue
        b['binarySHA256']=sha(image);h['binarySHA256']=sha(host)
        nm=call(['xcrun','nm','-m',image],'image-symbols-'+mode);records.append(dict(nm,kind='image-symbols',mode=mode,pass_=nm['exitCode']==0))
        exports=call(['xcrun','dyld_info','-exports',image],'image-exports-'+mode);text=Path(exports['stdout']).read_text();hidden=['_sigaction','_signal','_pthread_create','_pthread_kill','_pthread_detach','_pthread_cancel','_kill','_killpg','_raise','_sigprocmask'];names=[line.split()[-1] for line in text.splitlines() if line.split() and line.strip().startswith('0x')];records.append(dict(exports,kind='export-boundary',mode=mode,pass_=exports['exitCode']==0 and not any(name in names for name in hidden)))
        for case in (CASES if mode=='plain' else ['sanitizer-startup']):
            r=call([host,image,case],mode+'-'+case,env);stdout=Path(r['stdout']).read_text();stderr=Path(r['stderr']).read_text();r.update(kind='case',mode=mode,case=case,pass_=r['exitCode']==0 and not r['timedOut'] and 'DOMAIN_CASE '+case+' PASS' in stdout and not any(s in stderr for s in ['ERROR: AddressSanitizer','runtime error:','WARNING: ThreadSanitizer']));records.append(r);print(mode+' '+case+' '+('PASS' if r['pass_'] else 'FAIL'),flush=True)
            if mode=='plain' and not r['pass_']:break
    for path,r in inputs.items():r['afterSHA256']=sha(Path(path));r['frozenAfterSHA256']=sha(Path(r['frozen']));r['unchanged']=r['beforeSHA256']==r['afterSHA256'] and r['frozenSHA256']==r['frozenAfterSHA256']
    good=all(r['pass_'] for r in records) and len([r for r in records if r['kind']=='case'])==len(CASES)+2 and all(r['unchanged'] for r in inputs.values())
    (out/'receipt.json').write_text(json.dumps({'status':'pass' if good else 'fail','scope':__doc__,'inputs':inputs,'records':records,'limits':['Plain real-signal/lifecycle cases only; sanitizer startup refuses occupied kernel slots and does not disable their handlers','Image calls ordinary libc declarations in separate TU, locally resolved hidden replacements; host linked separately uses actual libc','Join precedes finish/dlclose and completion of host TSD retirement, never infer unload from lease count alone','Host seam only substitutes supplied bind/create callbacks for explicit failures and queues a real signal; no runtime source changed','Compile-only iPhoneOS/simulator objects not linked/loaded/run','No fatal faults/process signals/device/app/game/MRI; recoverable VTALRM only']},indent=2)+'\n');print('receipt',out/'receipt.json');return 0 if good else 1
if __name__=='__main__':raise SystemExit(main())
