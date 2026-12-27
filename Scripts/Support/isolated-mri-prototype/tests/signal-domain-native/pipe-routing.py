#!/usr/bin/env python3
"""Directed process-SIGPIPE routing. Only broker objects and own macOS CLI."""
import argparse,hashlib,json,os,resource,shutil,signal,subprocess,time
from pathlib import Path
HERE=Path(__file__).resolve().parent;MODULE=HERE.parent.parent
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def main():
    ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--output',type=Path,required=True);a=ap.parse_args();out=a.output.resolve()
    if out.exists():ap.error('New output required')
    out.mkdir(parents=True);frozen=out/'frozen';inputs={};records=[]
    historical=MODULE.parents[2]/'output/bloque2-resume-2026-10-02/signal-domain-native/disarm-pipe-contract-run-2';image=historical/'plain-domain.dylib'
    for source,relative in [(MODULE/'app/session-signal-broker.c','app/session-signal-broker.c'),(MODULE/'app/session-signal-broker.h','app/session-signal-broker.h'),(MODULE/'session-signal-domain.h','session-signal-domain.h'),(HERE/'pipe-routing-host.c','pipe-routing-host.c'),(Path(__file__),'pipe-routing.py'),(historical/'frozen/app/session-signal-broker.c','old/session-signal-broker.c'),(historical/'frozen/app/session-signal-broker.h','old/session-signal-broker.h')]:
        source=source.resolve();dest=frozen/relative;dest.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(source,dest);dest.chmod(dest.stat().st_mode&~0o222);inputs[str(source)]={'beforeSHA256':sha(source),'frozen':str(dest),'copySHA256':sha(dest)};assert sha(source)==sha(dest)
    inputs[str(image.resolve())]={'beforeSHA256':sha(image)}
    def call(argv,name):
        def limits():resource.setrlimit(resource.RLIMIT_CORE,(0,0))
        start=time.monotonic();p=subprocess.Popen(list(map(str,argv)),stdout=subprocess.PIPE,stderr=subprocess.PIPE,env={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin'},start_new_session=True,preexec_fn=limits);timeout=False
        try:o,e=p.communicate(timeout=15)
        except subprocess.TimeoutExpired:timeout=True;os.killpg(p.pid,signal.SIGKILL);o,e=p.communicate()
        stdout=out/(name+'.stdout.txt');stderr=out/(name+'.stderr.txt');stdout.write_bytes(o);stderr.write_bytes(e)
        return {'command':list(map(str,argv)),'exitCode':p.returncode,'shellEquivalentExitCode':128-p.returncode if p.returncode<0 else p.returncode,'timedOut':timeout,'seconds':round(time.monotonic()-start,3),'stdout':str(stdout),'stderr':str(stderr)}
    flags=['-std=gnu11','-O2','-g','-Wall','-Wextra','-Werror','-pthread','-I'+str(frozen)]
    for sdk,target in [('macosx','arm64-apple-macosx14.0'),('iphoneos','arm64-apple-ios18.0'),('iphonesimulator','arm64-apple-ios18.0-simulator')]:
        sdkroot=subprocess.check_output(['xcrun','--sdk',sdk,'--show-sdk-path'],text=True).strip();obj=out/(sdk+'-broker.o');r=call(['xcrun','clang','-target',target,'-isysroot',sdkroot]+flags+['-c',frozen/'app/session-signal-broker.c','-o',obj],'compile-'+sdk);r.update(kind='broker-compile-only',pass_=r['exitCode']==0 and not r['timedOut']);records.append(r)
        if r['pass_']:r['objectSHA256']=sha(obj)
    for name,source in [('current',frozen/'app/session-signal-broker.c'),('old',frozen/'old/session-signal-broker.c')]:
        host=out/(name+'-host');b=call(['xcrun','clang']+flags+[frozen/'pipe-routing-host.c',source,'-o',host],'build-'+name);b.update(kind='host-build',pass_=b['exitCode']==0 and not b['timedOut']);records.append(b)
        if not b['pass_']:continue
        b['binarySHA256']=sha(host)
        for mode in (['default','prior-ignore','custom-reject'] if name=='current' else ['negative-default']):
            r=call([host,image,mode],name+'-'+mode);text=Path(r['stdout']).read_text();expectedNegative=name=='old';r.update(kind='case',mode=mode,expectedNegative=expectedNegative)
            if expectedNegative:r['pass_']=r['exitCode']==-signal.SIGPIPE and r['shellEquivalentExitCode']==141 and 'mainOwned=0 writerBlocksPIPE=1 mainPeerEligible=1' in text and not r['timedOut']
            else:r['pass_']=r['exitCode']==0 and not r['timedOut'] and ('PIPE_ROUTING '+mode+' PASS') in text
            records.append(r);print(name+' '+mode+' '+('PASS' if r['pass_'] else 'FAIL')+' exit='+str(r['exitCode']),flush=True)
    for path,r in inputs.items():r['afterSHA256']=sha(Path(path));r['unchanged']=r['beforeSHA256']==r['afterSHA256']
    good=len([r for r in records if r['kind']=='case'])==4 and all(r['pass_'] for r in records) and all(r['unchanged'] for r in inputs.values())
    (out/'receipt.json').write_text(json.dumps({'status':'pass' if good else 'fail','scope':__doc__,'inputs':inputs,'records':records,'limits':['No MRI/app/game/simulator/device or v28 build access','Reuse of earlier real macOS domain/actions/dispatch/mask fixture image; those runtime sources not changed/recompiled','Writer blocks SIGPIPE; main/peer eligible; permanent startup policy consumes process-native SIGPIPE regardless of TSD','F_GETNOSIGPIPE only queried; no F_SETNOSIGPIPE or fileglob mutations','Negative reconstructed with frozen older broker in same new caller; expected SIGPIPE141 in CLI child with RLIMIT_CORE0','Does not change attribution/expectations of previous real-MRI failures or prove Process.kill VM semantics','Only current broker object compiled for iOS; never linked/loaded/run']},indent=2)+'\n');print(out/'receipt.json');return 0 if good else 1
if __name__=='__main__':raise SystemExit(main())
