#!/usr/bin/env python3
"""Four directed macOS children plus two safe, fixture-FD-only negatives."""
import argparse, datetime, hashlib, json, os, re, shutil, signal, subprocess, time
from pathlib import Path
HERE=Path(__file__).resolve().parent
PINS={'session-stdio.c':'12ab6c2d4d758e32aebe0a727ec55824aac1c475173c178e91ef8cee471c2ad1','session-stdio.h':'bd1328e21a67ea1c3db4423fe92e52f331b395d1973b11fed34704a6072af105','session-stdio-interpose.c':'59e4e6cc75d63e1f75ff6062e7457997513e473bf9356c963acaf288773b4041','verify-stdio-link.py':'58ac7c894cfa0e84e99b0059c5f5640e4755a6791754c928b050903de8fdba50'}
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def require(ok,msg):
    if not ok:raise ValueError(msg)
def main():
    ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--output',type=Path,required=True);ap.add_argument('--old-frozen',type=Path,required=True);args=ap.parse_args()
    out=args.output.resolve();f=out/'frozen';require(not (out/'receipt.json').exists(),'Unused pre-frozen output required')
    for name,pin in PINS.items():require(sha(f/name)==pin,'Source mismatch '+name)
    inputs={str(f/n):pin for n,pin in PINS.items()}
    for name in ['host.c','caller.c','run.py','README.md']:
        d=f/name;shutil.copy2(HERE/name,d);d.chmod(0o444);inputs[str(d)]=sha(d)
    old=out/'old-frozen';old.mkdir()
    for name in ['session-stdio.c','session-stdio.h','session-stdio-interpose.c']:
        src=args.old_frozen/name;require(sha(src)!=PINS[name],'Old source equals candidate '+name)
        d=old/name;shutil.copy2(src,d);d.chmod(0o444);inputs[str(d)]=sha(d)
    receipt={'schema':1,'status':'running','createdUTC':datetime.datetime.now(datetime.timezone.utc).isoformat(),'inputs':inputs,'builds':[],'cases':[],'verifiers':[],'noMRIAppsDevices':True,'limits':'Syscall ABI rejection only. No select suites or FILE tracking semantics repeated.'}
    def save():(out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
    def call(argv,name,env=None):
        childenv={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin'};childenv.update(env or {});start=time.monotonic()
        p=subprocess.Popen(list(map(str,argv)),env=childenv,stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.PIPE,start_new_session=True);timed=False
        try:stdout,stderr=p.communicate(timeout=15)
        except subprocess.TimeoutExpired:timed=True;os.killpg(p.pid,signal.SIGKILL);stdout,stderr=p.communicate()
        x=out/(name+'.stdout.txt');y=out/(name+'.stderr.txt');x.write_bytes(stdout);y.write_bytes(stderr)
        return {'argv':list(map(str,argv)),'exitCode':p.returncode,'timedOut':timed,'seconds':round(time.monotonic()-start,3),'stdout':str(x),'stderr':str(y)}
    def build(argv,name):
        row=call(argv,name);receipt['builds'].append(row);save();require(row['exitCode']==0 and not row['timedOut'],'Build failed '+name)
    try:
        common=['xcrun','clang','-std=gnu11','-O1','-g','-fno-omit-frame-pointer','-Wall','-Wextra','-Werror']
        for mode,flags,env in [('plain',[],{}),('asan-ubsan',['-fsanitize=address,undefined'],{'ASAN_OPTIONS':'detect_leaks=0:halt_on_error=1','UBSAN_OPTIONS':'halt_on_error=1:print_stacktrace=1'})]:
            image=out/(mode+'-image.dylib');host=out/(mode+'-host')
            build(common+flags+['-dynamiclib','-fvisibility=hidden',f/'session-stdio-interpose.c',f/'caller.c','-o',image],mode+'-image-build');build(common+flags+[f/'host.c','-o',host],mode+'-host-build')
            row=call(['python3',f/'verify-stdio-link.py',image,'--receipt',out/(mode+'-link-verifier.json')],mode+'-link-verifier');require(row['exitCode']==0 and not row['timedOut'],'Actual verifier rejected '+mode);v=json.loads((out/(mode+'-link-verifier.json')).read_text());require(v['pass'],'Link verifier not PASS');receipt['verifiers'].append(row);save()
            for abi in ['int','wide']:
                private=out/'children'/mode/abi;private.mkdir(parents=True);row=call([host,image,abi,private],mode+'-'+abi,env);text=Path(row['stdout']).read_text();err=Path(row['stderr']).read_text()
                row.update(mode=mode,abi=abi,pass_=row['exitCode']==0 and not row['timedOut'] and 'SYSCALL_CASE '+abi+' PASS' in text and not any(x in err for x in ['ERROR: AddressSanitizer','runtime error:']))
                receipt['cases'].append(row);save();print(mode,abi,'PASS' if row['pass_'] else 'FAIL',flush=True);require(row['pass_'],'Case failed '+mode+' '+abi)
        oldImage=out/'old-image.dylib';build(common+['-dynamiclib','-fvisibility=hidden',old/'session-stdio-interpose.c',f/'caller.c','-o',oldImage],'old-image-build')
        for abi in ['int','wide']:
            private=out/'children'/'old-negative'/abi;private.mkdir(parents=True);row=call([out/'plain-host',oldImage,abi,private],'old-negative-'+abi);text=Path(row['stdout']).read_text()
            match=re.search(r'close=0 closeErrno=0 fdPreserved=0 fdQueryErrno=9 getpid=(\d+) getpidErrno=0 childPID=(\d+)',text)
            row.update(abi=abi,expectedFailure=True,pass_=row['exitCode']==1 and not row['timedOut'] and bool(match) and match.group(1)==match.group(2));receipt['cases'].append(row);save();require(row['pass_'],'Old wrapper did not discriminate '+abi)
        for platform,sdk,target in [('mac','macosx','arm64-apple-macos14.0'),('device','iphoneos','arm64-apple-ios18.0'),('simulator','iphonesimulator','arm64-apple-ios18.0-simulator')]:
            row=call(['xcrun','--sdk',sdk,'--show-sdk-path'],'sdk-'+platform);require(row['exitCode']==0,'SDK lookup failed');sdkpath=Path(row['stdout']).read_text().strip()
            build(['xcrun','clang','-std=gnu11','-O2','-Wall','-Wextra','-Werror','-target',target,'-isysroot',sdkpath,'-c',f/'session-stdio-interpose.c','-o',out/(platform+'-adapter.o')],'compile-'+platform)
        receipt['status']='pass'
    except Exception as error:receipt['status']='fail';receipt['failure']=str(error)
    receipt['inputsAfter']={p:sha(Path(p)) for p in inputs};receipt['allFrozenInputsUnchanged']=all(pin==receipt['inputsAfter'][p] for p,pin in inputs.items());receipt['artifactHashes']={str(p):sha(p) for p in out.iterdir() if p.suffix in ['.dylib','.o'] or p.name.endswith('-host')};save()
    return 0 if receipt['status']=='pass' and receipt['allFrozenInputsUnchanged'] else 1
if __name__=='__main__':raise SystemExit(main())
