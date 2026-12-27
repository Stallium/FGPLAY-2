#!/usr/bin/env python3
"""Exact prototype PublishedBindingData, synthetic ownership/root-address tests (not MRI)."""
import argparse,difflib,hashlib,importlib.util,json,re,shutil,subprocess
from pathlib import Path
ROOT=Path(__file__).resolve().parents[6];HERE=Path(__file__).resolve().parent
STAGE=Path('/tmp/rpgmr-session-v39-patch-stage-20261003/ThirdParty/mkxp-z-apple-mobile')
OLD=ROOT/'output/bloque2-resume-2026-10-03/private-binding-integration/v40-session-app.patch'
spec=importlib.util.spec_from_file_location('extract',ROOT/'Scripts/ios-engine/test-resource-disposal.py');extract=importlib.util.module_from_spec(spec);spec.loader.exec_module(extract)
CASES=['completed-status0','completed-status1','incomplete-return','native-throw-incomplete','native-throw-completed','constructor-allocation-failure','constructor-throw-before-publication','register-first-failure','register-partial-failure','main-failure-retains','main-failure-complete']
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def main():
 ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--output',type=Path,required=True);args=ap.parse_args();out=args.output.resolve()
 if out.exists():ap.error('New output required')
 out.mkdir(parents=True);frozen=out/'frozen';frozen.mkdir();records=[];failure=None
 paths=[STAGE/'binding/binding-mri.cpp',STAGE/'src/main.cpp',ROOT/'Scripts/Support/isolated-mri-prototype/app/session-app.patch',OLD,HERE/'host.cpp',Path(__file__).resolve(),ROOT/'Scripts/ios-engine/test-resource-disposal.py']
 for engine in ['mkxp-z','mkxp-z-apple-mobile']:paths.extend(ROOT/'ThirdParty'/engine/'binding'/('binding-util.'+ext)for ext in ['h','cpp'])
 pins={str(p):sha(p)for p in paths}
 for i,p in enumerate(paths):shutil.copy2(p,frozen/(str(i)+'-'+p.name))
 def call(command,label,env=None):
  environment={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin'};environment.update(env or {})
  try:p=subprocess.run(list(map(str,command)),capture_output=True,timeout=20,env=environment);stdout=p.stdout;stderr=p.stderr;code=p.returncode;timed=False
  except subprocess.TimeoutExpired as e:stdout=e.stdout or b'';stderr=e.stderr or b'';code=None;timed=True
  op=out/(label+'.stdout.txt');ep=out/(label+'.stderr.txt');op.write_bytes(stdout);ep.write_bytes(stderr);return{'command':list(map(str,command)),'exit':code,'timeout':timed,'stdout':str(op),'stderr':str(ep)}
 checks={};extractions={}
 try:
  source=(STAGE/'binding/binding-mri.cpp').read_text();main=(STAGE/'src/main.cpp').read_text();structure=extract.function(source,'struct PublishedBindingData')+';\n';failureMain=extract.function(main,'void mkxp_rgssThreadShutdownAfterFailure(void *userdata)')
  util=(ROOT/'ThirdParty/mkxp-z-apple-mobile/binding/binding-util.h').read_text();enum=extract.function(util,'enum RbException')+';\n';fields=[]
  for field in ['exc','buttoncodeHash']:
   matches=re.findall(r'^\s*VALUE\s+'+field+r'[^;]*;',util,re.M);assert len(matches)==1;fields.append(matches[0].strip())
  for engine in ['mkxp-z','mkxp-z-apple-mobile']:
   u=(ROOT/'ThirdParty'/engine/'binding/binding-util.cpp').read_text();ctor=u[u.index('RbData::RbData()'):].splitlines()[0];dtor=extract.function(u,'RbData::~RbData()');assert ': exc{}, buttoncodeHash(Qnil)' in ctor and re.fullmatch(r'RbData::~RbData\(\)\s*\{\s*\}',dtor)
   checks[engine+'-initialization']=True;checks[engine+'-empty-RbData-destructor']=True
  assert structure.count('rb_gc_register_address')==2 and 'for (VALUE &value : data->exc)' in structure
  assert structure.index('setBindingData(data)')<structure.index('rb_gc_register_address')
  dtor=extract.function(structure,'~PublishedBindingData()');assert 'rb_gc_' not in dtor and dtor.index('rpgmr_session_cleanup_complete()')<dtor.index('setBindingData(nullptr)')<dtor.index('delete data')
  gate=extract.function(failureMain,'if (!rpgmrCanRestoreHostDirectory())');assert 'return;' in gate and 'setBindingData' not in gate and 'rgssThreadShutdown(' not in gate
  assert failureMain.index(gate)<failureMain.index('setBindingData(nullptr)')<failureMain.index('rgssThreadShutdown(')
  normal=extract.function(main,'static int rgssThreadFunImpl(void *userdata)');assert normal.index('binding->execute();')<normal.index('if (!rpgmrSessionCleanupComplete())')<normal.index('rgssThreadShutdown(threadData);')
  checks.update(publicationBeforeRoots=True,noRubyAPIInDestructor=True,failureQuarantineBeforeClearAndShutdown=True,normalCleanupGateBeforeRGSSShutdown=True)
  patch=OLD.read_text();oldStruct=extract.function('\n'.join(line[1:] for line in patch.splitlines()if line.startswith('+') and not line.startswith('+++')),'struct PublishedBindingData')+';\n'
  assert 'RbData *data;' not in oldStruct and 'setBindingData(nullptr)' in oldStruct
  for name,body in [('published.inc',structure),('failure-main.inc',failureMain),('real-enum.inc',enum),('real-value-fields.inc','\n'.join(fields)+'\n')]: (out/name).write_text(body);extractions[name]=hashlib.sha256(body.encode()).hexdigest()
  for mode,flags,env in [('plain',[],{}),('asan-ubsan',['-fsanitize=address,undefined','-fno-sanitize-recover=all'],{'ASAN_OPTIONS':'detect_leaks=0:halt_on_error=1','UBSAN_OPTIONS':'halt_on_error=1'})]:
   binary=out/('host-'+mode);r=call(['xcrun','clang++','-std=c++14','-O1','-g','-Wall','-Wextra','-Werror','-Wno-unused-function','-pthread','-fno-omit-frame-pointer','-DOLD_CONTROL=0','-I',out,HERE/'host.cpp','-o',binary]+flags,'build-'+mode);r.update(kind='build',pass_=r['exit']==0 and not r['timeout']);r['pass']=r.pop('pass_');records.append(r)
   if not r['pass']:raise RuntimeError('Build failed '+mode)
   for case in CASES:
    r=call([binary,case],mode+'-'+case,env);r.update(kind='case',mode=mode,case=case,pass_=r['exit']==0 and not r['timeout'] and Path(r['stdout']).read_text().startswith('PASS '+case+' exc_slots=11 roots=12 '));r['pass']=r.pop('pass_');records.append(r);print(mode+' '+case+' '+str(r['pass']),flush=True)
    if not r['pass']:raise RuntimeError('First case failed '+mode+' '+case)
  negative=out/'old-clearing-control';negative.mkdir()
  for name in ['failure-main.inc','real-enum.inc','real-value-fields.inc']:shutil.copy2(out/name,negative/name)
  (negative/'published.inc').write_text(oldStruct);(negative/'current-vs-old.diff').write_text(''.join(difflib.unified_diff(oldStruct.splitlines(True),structure.splitlines(True),fromfile='old exact plus-lines v40 patch',tofile='current exact staged structure')))
  binary=out/'old-control';r=call(['xcrun','clang++','-std=c++14','-O1','-g','-DOLD_CONTROL=1','-pthread','-I',negative,HERE/'host.cpp','-o',binary],'build-old-control');r.update(kind='negative-build',pass_=r['exit']==0 and not r['timeout']);r['pass']=r.pop('pass_');records.append(r)
  if not r['pass']:raise RuntimeError('Old control build failed')
  r=call([binary,'native-throw-incomplete'],'old-control-native-throw-incomplete');r.update(kind='original-clearing-negative',pass_=r['exit']==1 and not r['timeout'] and 'shState->binding && allocated==1' in Path(r['stderr']).read_text());r['pass']=r.pop('pass_');records.append(r)
  if not r['pass']:raise RuntimeError('Old clearing control did not discriminate')
 except Exception as e:failure=repr(e)
 inputs={p:{'before':h,'after':sha(Path(p)),'unchanged':h==sha(Path(p))}for p,h in pins.items()};passed=not failure and all(x['pass']for x in records) and sum(x['kind']=='case'for x in records)==22 and all(x['unchanged']for x in inputs.values())
 (out/'receipt.json').write_text(json.dumps({'status':'pass'if passed else'fail','failure':failure,'inputs':inputs,'sourceChecks':checks,'extractedSHA256':extractions,'records':records,'scope':__doc__,'limits':['Exact staged PublishedBindingData and failure-main method; enum and heap VALUE fields actual; RbData ctor/dtor and Ruby/SharedState are explicit stubs','12 captured root addresses prove pointer slots/order/ownership only, not MRI GC or compaction validity','C++ throw/allocation failures only: Ruby rb_raise/longjmp not exercised','Pinned incomplete or registration-failure heap is rescued by fixture only after assertions, no production late-recovery acceptance','Original v40 plus-lines structure control demonstrates clearing/null regression safely; no dangling stack dereference','Main normal order inspected, not executed; failure method compiled with stubs, not EngineHost integration','No MRI/app/game/sim/device; LeakSanitizer disabled; actual empty RbData destructor verified by source']},indent=2)+'\n');print(out/'receipt.json');return 0 if passed else 1
if __name__=='__main__':raise SystemExit(main())
