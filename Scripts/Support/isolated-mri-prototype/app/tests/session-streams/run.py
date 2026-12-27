#!/usr/bin/env python3
"""Compile/link actual session-streams.cpp, native disposable CLI children only."""
import argparse,hashlib,json,os,shutil,subprocess
from pathlib import Path
ROOT=Path(__file__).resolve().parents[6]
HERE=Path(__file__).resolve().parent
APP=HERE.parents[1]
CASES=['eof-tags','pretransfer-destructor','transfer-reuse','spam-budget','idle-finish','bounded-last-burst','descriptor-exhaustion','double-open','null-sink','closed-standard']
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def main():
 ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--output',type=Path,required=True);args=ap.parse_args();out=args.output.resolve()
 if out.exists():ap.error('New output directory required')
 out.mkdir(parents=True);paths=[APP/'session-streams.cpp',APP/'session-streams.h',HERE/'host.cpp',Path(__file__).resolve()];pins={str(p):sha(p) for p in paths};frozen=out/'frozen';frozen.mkdir()
 for p in paths:shutil.copy2(p,frozen/p.name)
 records=[];failure=None
 def call(command,name,timeout=15,env=None):
  environment={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin'};environment.update(env or {})
  try:r=subprocess.run(list(map(str,command)),capture_output=True,env=environment,timeout=timeout);stdout=r.stdout;stderr=r.stderr;code=r.returncode;timed=False
  except subprocess.TimeoutExpired as e:stdout=e.stdout or b'';stderr=e.stderr or b'';code=None;timed=True
  op=out/(name+'.stdout.txt');ep=out/(name+'.stderr.txt');op.write_bytes(stdout);ep.write_bytes(stderr)
  return {'command':list(map(str,command)),'exit':code,'timeout':timed,'stdout':str(op),'stderr':str(ep)}
 try:
  for mode,flags,env in [('plain',[],{}),('asan-ubsan',['-fsanitize=address,undefined','-fno-sanitize-recover=all'],{'ASAN_OPTIONS':'detect_leaks=0:halt_on_error=1','UBSAN_OPTIONS':'halt_on_error=1'})]:
   binary=out/('host-'+mode);r=call(['xcrun','clang++','-std=c++14','-O1','-g','-Wall','-Wextra','-Werror','-pthread','-fno-omit-frame-pointer','-I',frozen,frozen/'session-streams.cpp',frozen/'host.cpp','-o',binary]+flags,'build-'+mode,30);r.update(kind='build',pass_=r['exit']==0 and not r['timeout']);r['pass']=r.pop('pass_');records.append(r)
   if not r['pass']:raise RuntimeError('Build failed '+mode)
   for case in CASES:
    work=out/(mode+'-'+case+'-owned');work.mkdir();r=call([binary,case,work],mode+'-'+case,15,env);r.update(kind='case',mode=mode,case=case,pass_=r['exit']==0 and not r['timeout'] and 'PASS '+case+' FD/kernel/mask/altstack/host0-2/foreign preserved' in Path(r['stdout']).read_text());r['pass']=r.pop('pass_');records.append(r);print(mode+' '+case+' '+str(r['pass']),flush=True)
    if not r['pass']:raise RuntimeError('First case failure '+mode+' '+case)
  for sdk,target in [('macosx','arm64-apple-macos14.0'),('iphoneos','arm64-apple-ios18.0'),('iphonesimulator','arm64-apple-ios18.0-simulator')]:
   sdkpath=subprocess.check_output(['xcrun','--sdk',sdk,'--show-sdk-path'],text=True).strip();r=call(['xcrun','--sdk',sdk,'clang++','-std=c++14','-Wall','-Wextra','-Werror','-isysroot',sdkpath,'-target',target,'-I',frozen,'-c',frozen/'session-streams.cpp','-o',out/(sdk+'.o')],'compile-'+sdk,30);r.update(kind='platform-object',platform=sdk,pass_=r['exit']==0 and not r['timeout']);r['pass']=r.pop('pass_');records.append(r)
   if not r['pass']:raise RuntimeError('Object compilation failed '+sdk)
 except Exception as e:failure=repr(e)
 inputs={p:{'before':h,'after':sha(Path(p)),'unchanged':h==sha(Path(p))}for p,h in pins.items()}
 passed=not failure and all(x['pass'] for x in records) and sum(x['kind']=='case' for x in records)==20 and all(x['unchanged'] for x in inputs.values())
 (out/'receipt.json').write_text(json.dumps({'status':'pass' if passed else 'fail','failure':failure,'scope':__doc__,'inputs':inputs,'records':records,'limits':['Actual module compiled and linked, no copied lifetime logic or stubs','Host sandbox standard descriptors/files/pipes only in child, no Ruby/app/game/device/sim','Before-transfer destructor models rejected runtime handoff, does not inject std::thread creation failure','Native thread count is not measured; finish uses actual std::thread join and callback-after-finish assertions','Idle bound2s is safety/nonhang assertion, not performance or exact16ms guarantee','Leaked writer control intentionally violates runtime-destroy-first contract, no complete lastburst delivery claim','LeakSanitizer disabled; FD/signal/mask/altstack exact baseline gates performed']},indent=2)+'\n');print(out/'receipt.json');return 0 if passed else 1
if __name__=='__main__':raise SystemExit(main())
