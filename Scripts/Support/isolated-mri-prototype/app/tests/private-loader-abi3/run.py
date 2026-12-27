#!/usr/bin/env python3
"""Real ABI3 loader/runtime/streams/broker, synthetic VM lifecycle only."""
import argparse,datetime,hashlib,json,re,shutil,subprocess,time
from pathlib import Path
HERE=Path(__file__).resolve().parent
PROTOTYPE=HERE.parents[2]
ROOT=HERE.parents[5]
ENGINE=ROOT/'ThirdParty/mkxp-z-apple-mobile/src'
CASES=['metadata-switch','old-abi','missing-observer','hidden-observer','startup-required','pin-version','normal18','normal19','normal31','dynamic-failure','environment-failure','time-failure','cleanup-incomplete','pending-worker','native-quarantine']
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def call(argv,stem,timeout=30):
 start=time.monotonic()
 try:
  p=subprocess.run([str(a) for a in argv],capture_output=True,timeout=timeout);exit=p.returncode;out=p.stdout;err=p.stderr;timed=False
 except subprocess.TimeoutExpired as e:exit=None;out=e.stdout or b'';err=e.stderr or b'';timed=True
 stem.with_suffix('.stdout.log').write_bytes(out);stem.with_suffix('.stderr.log').write_bytes(err)
 return {'argv':[str(a) for a in argv],'exit':exit,'timeout':timed,'seconds':time.monotonic()-start,'stdout':str(stem.with_suffix('.stdout.log')),'stderr':str(stem.with_suffix('.stderr.log'))}
def main():
 ap=argparse.ArgumentParser();ap.add_argument('--output',type=Path,required=True);a=ap.parse_args()
 if a.output.exists():ap.error('Fresh output required')
 out=a.output.resolve();out.mkdir(parents=True);f=out/'frozen';f.mkdir()
 files=[PROTOTYPE/'app'/n for n in ['session-image.cpp','session-image.h','session-runtime.cpp','session-runtime.h','session-streams.cpp','session-streams.h','session-signal-broker.c','session-signal-broker.h','session-app.patch']]+[PROTOTYPE/n for n in ['session-signal-domain.h','session-dynamic-loader.h']]+[ENGINE/n for n in ['binding.h','app_bridge.h','runtime-session-options.h']]+[HERE/n for n in ['run.py','host.cpp','image.cpp','README.md']]
 before={str(p):sha(p) for p in files}
 for p in files:shutil.copy2(p,f/p.name)
 patch=(f/'session-app.patch').read_text()
 review={'executeBeforeCleanupGateBeforeResourceShutdownBeforeRelease':bool(re.search(r'binding->execute\(\);\s*\+  if \(!rpgmrSessionCleanupComplete\(\)\).*?\n   rgssThreadShutdown\(threadData\);\s*\+  if \(!rpgmrReleaseSessionImage\(\)\)',patch,re.S)),
         'loaderCallsRealVerifyBoundary':'privateRuntime->verifyCleanupBoundary()' in (f/'session-image.cpp').read_text(),
         'realRuntimeVerifyFunction':'bool RPGMRPrivateRuntime::verifyCleanupBoundary()' in (f/'session-runtime.cpp').read_text(),
         'scope':'inspection of prototype patch only; SDL/main resource shutdown is not executed'}
 cases=[];calls=[];failure=None;images=[]
 try:
  if not all(v for k,v in review.items() if k!='scope'):raise RuntimeError('Source cleanup boundary order not established')
  flags=['-std=c++14','-O1','-g','-Wall','-Wextra','-Werror','-DMKXPZ_BUILD_XCODE=1','-I',f]
  folder=out/'plain';folder.mkdir()
  for version in [18,19,31]:
   for abi in ([3,2] if version==18 else [3]):
    name='RPGMRRuby'+str(version);destination=(folder if abi==3 else out/'old-abi')/'Frameworks'/(name+'.framework')/name;destination.parent.mkdir(parents=True)
    row=call(['xcrun','clang++',*flags,'-dynamiclib','-undefined','dynamic_lookup','-DFIXTURE_VERSION='+str(version),'-DFIXTURE_ABI='+str(abi),f/'image.cpp','-o',destination],out/('build-image-'+str(version)+'-abi'+str(abi)));calls.append(row)
    if row['exit'] or row['timeout']:raise RuntimeError('Image fixture build failed')
    images.append({'path':str(destination),'before':sha(destination),'version':version,'abi':abi})
    symbolRow=call(['xcrun','nm','-gU',destination],out/('exports-'+str(version)+'-abi'+str(abi)));calls.append(symbolRow)
    if symbolRow['exit'] or '_rpgmr_session_set_gc_observer' not in Path(symbolRow['stdout']).read_text():raise RuntimeError('GC observer must be an exported symbol')
  for negative,define in [('missing-observer','FIXTURE_MISSING_GC_OBSERVER'),('hidden-observer','FIXTURE_HIDDEN_GC_OBSERVER')]:
   destination=out/negative/'Frameworks/RPGMRRuby18.framework/RPGMRRuby18';destination.parent.mkdir(parents=True)
   row=call(['xcrun','clang++',*flags,'-dynamiclib','-undefined','dynamic_lookup','-DFIXTURE_VERSION=18','-D'+define,f/'image.cpp','-o',destination],out/('build-'+negative));calls.append(row)
   if row['exit'] or row['timeout']:raise RuntimeError('Negative observer fixture build failed')
   images.append({'path':str(destination),'before':sha(destination),'version':18,'abi':3,'negative':negative})
   row=call(['xcrun','nm','-gU',destination],out/('exports-'+negative));calls.append(row)
   if row['exit'] or '_rpgmr_session_set_gc_observer' in Path(row['stdout']).read_text():raise RuntimeError('Negative observer incorrectly exported')
   if negative=='hidden-observer':
    row=call(['xcrun','nm',destination],out/'locals-hidden-observer');calls.append(row)
    if row['exit'] or '_rpgmr_session_set_gc_observer' not in Path(row['stdout']).read_text():raise RuntimeError('Hidden observer control lacks its local symbol')
  broker=folder/'broker.o'
  row=call(['xcrun','clang','-std=c11','-Wall','-Wextra','-Werror','-I',f,'-c',f/'session-signal-broker.c','-o',broker],out/'build-broker');calls.append(row)
  if row['exit'] or row['timeout']:raise RuntimeError('Real broker build failed')
  host=folder/'host'
  row=call(['xcrun','clang++',*flags,'-pthread','-Wl,-export_dynamic',f/'session-image.cpp',f/'session-runtime.cpp',f/'session-streams.cpp',f/'host.cpp',broker,'-framework','CoreFoundation','-o',host],out/'build-host',60);calls.append(row)
  if row['exit'] or row['timeout']:raise RuntimeError('Real loader/runtime/streams fixture build failed')
  shutil.copy2(host,out/'old-abi/host')
  for negative in ['missing-observer','hidden-observer']:shutil.copy2(host,out/negative/'host')
  for case in CASES:
   work=out/('case-'+case);work.mkdir();save=work/'save';runtime=work/'runtime';save.mkdir();runtime.mkdir()
   executable=out/case/'host' if case in ['old-abi','missing-observer','hidden-observer'] else host
   row=call([executable,case,save,runtime],work/'process',20);calls.append(row)
   text=Path(row['stdout']).read_text(errors='replace');passed=row['exit']==0 and not row['timeout'] and 'PASS '+case+' assertions=' in text and 'mock-contract-failure' not in Path(row['stderr']).read_text(errors='replace')
   if case in ['missing-observer','hidden-observer']:passed=passed and 'RPGMR_IMAGE_MISSING_GC_OBSERVER' in Path(row['stderr']).read_text(errors='replace')
   cases.append({'case':case,'pass':passed,'call':row})
   if not passed:raise RuntimeError('First fixture failure '+case)
 except Exception as e:failure=repr(e)
 unchanged={p:{'before':h,'after':sha(Path(p)),'unchanged':h==sha(Path(p))} for p,h in before.items()}
 for image in images:image['after']=sha(Path(image['path']));image['unchanged']=image['before']==image['after']
 passed=not failure and len(cases)==len(CASES) and all(c['pass'] for c in cases) and all(v['unchanged'] for v in unchanged.values()) and all(i['unchanged'] for i in images)
 receipt={'status':'pass' if passed else 'fail','failure':failure,'createdUTC':datetime.datetime.now(datetime.timezone.utc).isoformat(),'inputs':unchanged,'sourceInspection':review,'images':images,'calls':calls,'cases':cases,'limits':['Real loader/runtime/streams/broker macOS plain CLI; no apps, MRI, bindings, SDL, simulators, hardware or games','Synthetic ABI3 implements VM exports; delegate bind/unbind to real permanent broker; TLS/time/ENV/dynamic state are controlled mocks','CoreFoundation default timezone is real; values not dumped','Host resource destruction is synthetic ledger marker; separate static patch review establishes integration order','No ASan: real broker may conflict with sanitizer fatal handlers, plain directed baseline only','Quarantine pins synthetic image/streams and exits disposable process without global destructor teardown']}
 (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print(out/'receipt.json');return 0 if passed else 1
if __name__=='__main__':raise SystemExit(main())
