#!/usr/bin/env python3
"""Only the newly frozen select/pselect contract: bounded macOS CLI children."""
import argparse, datetime, hashlib, json, os, shutil, signal, subprocess, time
from pathlib import Path
HERE = Path(__file__).resolve().parent
CASES = ['small-high', 'dynamic-alias', 'timeout-closed', 'pselect-ready', 'pselect-base-mask', 'pselect-extended-mask']
PINS = {'session-stdio.c':'a8ef6e42dc6c95c2398286b5d12fc41fec462d6cc3c9194fa65c445edb6148cf', 'session-stdio.h':'b247f285a401c4466d94ecfa6a81836b21136fbe2834f6851979b52807c60c4d', 'session-stdio-interpose.c':'f8960301b3facc658d35b55bc41a6fdae36b524ee56a7514508e6d22601df285'}
def sha(p): return hashlib.sha256(p.read_bytes()).hexdigest()
def main():
    ap = argparse.ArgumentParser(description=__doc__); ap.add_argument('--output', type=Path, required=True); ap.add_argument('--baseline-build-receipt', type=Path, required=True); args = ap.parse_args()
    out=args.output.resolve(); frozen=out/'frozen'
    require=lambda ok,msg: None if ok else (_ for _ in ()).throw(ValueError(msg))
    require(out.is_dir() and (out/'source-pins.json').exists() and not (out/'receipt.json').exists(), 'Requires the pre-frozen, unused output directory')
    for name,pin in PINS.items(): require(sha(frozen/name)==pin, 'Frozen runtime pin mismatch '+name)
    previous=json.loads(args.baseline_build_receipt.read_text())
    for name in PINS:
        require(previous['inputSHA256'][name]!=PINS[name], 'Baseline must predate dynamic select: '+name)
        require(sha(args.baseline_build_receipt.parent/'inputs'/name)==previous['inputSHA256'][name], 'Historical baseline receipt SHA mismatch '+name)
    inputs={str(frozen/name):sha(frozen/name) for name in PINS}
    for name in ['host.c','caller.c','run.py','README.md']:
        dst=frozen/name; shutil.copy2(HERE/name,dst);dst.chmod(0o444);inputs[str(dst)]=sha(dst)
    receipt={'schema':1,'status':'running','createdUTC':datetime.datetime.now(datetime.timezone.utc).isoformat(),'cases':[],'builds':[],'staticChecks':[],'inputs':inputs,'noMRIAppsDevices':True,'runtimeSourceScope':'Exact pre-tracking frozen trio only; later live sources excluded'}
    def save(): (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
    def call(argv,stem,env=None):
        childenv={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin'};childenv.update(env or {})
        start=time.monotonic();p=subprocess.Popen(list(map(str,argv)),env=childenv,stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.PIPE,start_new_session=True)
        timed=False
        try: stdout,stderr=p.communicate(timeout=15)
        except subprocess.TimeoutExpired: timed=True;os.killpg(p.pid,signal.SIGKILL);stdout,stderr=p.communicate()
        a=out/(stem+'.stdout.txt');b=out/(stem+'.stderr.txt');a.write_bytes(stdout);b.write_bytes(stderr)
        return {'argv':list(map(str,argv)),'exitCode':p.returncode,'timedOut':timed,'seconds':round(time.monotonic()-start,3),'stdout':str(a),'stderr':str(b)}
    def build(argv,name):
        r=call(argv,name);receipt['builds'].append(r);save();require(r['exitCode']==0 and not r['timedOut'], 'Compile failed '+name)
    def static(image,name):
        records=[]
        for flag in ['-imports','-exports']:
            r=call(['xcrun','dyld_info',flag,image],name+flag);require(r['exitCode']==0,'dyld_info failed');records.append(r)
        r=call(['xcrun','nm','-m',image],name+'-symbols');require(r['exitCode']==0,'nm failed');records.append(r)
        receipt['staticChecks'].append({'image':str(image),'sha256':sha(image),'records':records});save()
    try:
        common=['xcrun','clang','-std=gnu11','-g','-O1','-fno-omit-frame-pointer','-Wall','-Wextra','-Werror','-pthread']
        for mode,flags,env in [('plain',[],{}),('asan-ubsan',['-fsanitize=address,undefined'],{'ASAN_OPTIONS':'detect_leaks=0:halt_on_error=1','UBSAN_OPTIONS':'halt_on_error=1:print_stacktrace=1'})]:
            image=out/(mode+'-image.dylib');host=out/(mode+'-host')
            build(common+flags+['-dynamiclib','-fvisibility=hidden',frozen/'session-stdio-interpose.c',frozen/'caller.c','-o',image],mode+'-image-build')
            build(common+flags+[frozen/'host.c','-o',host],mode+'-host-build');static(image,mode)
            for case in CASES:
                private=out/'children'/mode/case;private.mkdir(parents=True)
                r=call([host,image,case,private],mode+'-'+case,env)
                text=Path(r['stdout']).read_text(errors='replace');diagnostics=Path(r['stderr']).read_text(errors='replace')
                diagnostics+=(private/'host-err').read_text(errors='replace') if (private/'host-err').exists() else ''
                r.update(mode=mode,case=case,pass_=r['exitCode']==0 and not r['timedOut'] and 'SELECT_CASE '+case+' PASS' in text and not any(x in diagnostics for x in ['ERROR: AddressSanitizer','runtime error:','WARNING: ThreadSanitizer']))
                receipt['cases'].append(r);save();print(mode,case,'PASS' if r['pass_'] else 'FAIL',flush=True);require(r['pass_'],'Directed case failed '+mode+' '+case)
        baseline=out/'baseline-frozen';baseline.mkdir()
        for name in PINS:
            src=args.baseline_build_receipt.parent/'inputs'/name;require(sha(src)==previous['inputSHA256'][name],'Prior input changed')
            dst=baseline/name;shutil.copy2(src,dst);dst.chmod(0o444);inputs[str(dst)]=sha(dst)
        oldImage=out/'old-image.dylib';build(common+['-dynamiclib','-fvisibility=hidden',baseline/'session-stdio-interpose.c',frozen/'caller.c','-o',oldImage],'old-image-build')
        private=out/'children'/'old-negative';private.mkdir(parents=True)
        r=call([out/'plain-host',oldImage,'dynamic-alias',private],'old-negative-dynamic-alias')
        text=Path(r['stdout']).read_text();r.update(case='old-negative-dynamic-alias',expectedFailure=True,pass_=r['exitCode']==1 and not r['timedOut'] and 'DYNAMIC_ALIAS result=-1' in text and 'errno=45' in text)
        receipt['cases'].append(r);save();require(r['pass_'],'Old baseline did not discriminate')
        for platform,sdk,target in [('mac','macosx','arm64-apple-macos14.0'),('device','iphoneos','arm64-apple-ios18.0'),('simulator','iphonesimulator','arm64-apple-ios18.0-simulator')]:
            sdkCall=call(['xcrun','--sdk',sdk,'--show-sdk-path'],'sdk-'+platform);require(sdkCall['exitCode']==0,'SDK lookup failed');sdkPath=Path(sdkCall['stdout']).read_text().strip()
            for name in ['session-stdio.c','session-stdio-interpose.c']:
                obj=out/(platform+'-'+name+'.o');build(['xcrun','clang','-std=gnu11','-O2','-Wall','-Wextra','-Werror','-target',target,'-isysroot',sdkPath,'-c',frozen/name,'-o',obj],'compile-'+platform+'-'+name)
        receipt['status']='pass'
    except Exception as e:
        receipt['status']='fail';receipt['failure']=str(e)
    receipt['inputHashesAfter']={p:sha(Path(p)) for p in inputs};receipt['allFrozenInputsUnchanged']=all(receipt['inputHashesAfter'][p]==pin for p,pin in inputs.items());save()
    return 0 if receipt['status']=='pass' and receipt['allFrozenInputsUnchanged'] else 1
if __name__=='__main__': raise SystemExit(main())
