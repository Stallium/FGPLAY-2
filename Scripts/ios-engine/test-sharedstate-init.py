#!/usr/bin/env python3
"""Exact SharedState/Font lifetime methods, real ctor lists, explicit dependency stubs."""
import argparse,difflib,hashlib,importlib.util,json,os,re,shutil,subprocess
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
FIX=ROOT/'Tests/Fixtures/NativeSharedState/sharedstate.cpp'
EXTRACTOR=Path(__file__).with_name('test-resource-disposal.py')
spec=importlib.util.spec_from_file_location('resource_extractor',EXTRACTOR);extractor=importlib.util.module_from_spec(spec);spec.loader.exec_module(extractor)
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def default_fields(ctor):return 'screen(nullptr)'in ctor and'defaultFont(nullptr)'in ctor

def main():
 ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--output',type=Path,required=True);a=ap.parse_args();out=a.output.resolve()
 if out.exists():ap.error('Unique output required')
 out.mkdir(parents=True);engines=['mkxp-z-apple-mobile','mkxp-z'];paths=[FIX,EXTRACTOR,Path(__file__).resolve()]
 for e in engines:paths+=[ROOT/'ThirdParty'/e/'src/sharedstate.cpp',ROOT/'ThirdParty'/e/'src/display/font.cpp',ROOT/'ThirdParty'/e/'src/util/exception.h']
 pins={str(p):sha(p)for p in paths};frozen=out/'frozen';frozen.mkdir()
 for i,p in enumerate(paths):shutil.copy2(p,frozen/(str(i)+'-'+p.name))
 records=[];failure=None
 cases=['success-double-fini','successive-cycles','double-init-preserved']
 cases += ['cancellation-private-init:engine']
 cases += [stage+':bad_alloc'for stage in ['newGlobalIBO','newSharedState','newPrivate','newFont','newFontPrivate','private-member-constructor','font-default-assignment']]
 cases += [stage+':'+kind for stage in ['ensureSize','private-init','getScreen','FontinitDefaults','font-lookup']for kind in ['engine','std','bad_alloc','unknown']]
 def call(cmd,label,env=None):
  try:p=subprocess.run(list(map(str,cmd)),capture_output=True,timeout=20,env=env);so,se,code,timed=p.stdout,p.stderr,p.returncode,False
  except subprocess.TimeoutExpired as e:so,se,code,timed=e.stdout or b'',e.stderr or b'',None,True
  sop=out/(label+'.stdout.txt');sep=out/(label+'.stderr.txt');sop.write_bytes(so);sep.write_bytes(se);r={'command':list(map(str,cmd)),'exit':code,'timeout':timed,'stdout':str(sop),'stderr':str(sep)};records.append(r);return r
 try:
  for engine in engines:
   source=(ROOT/'ThirdParty'/engine/'src/sharedstate.cpp').read_text();font=(ROOT/'ThirdParty'/engine/'src/display/font.cpp').read_text();folder=out/engine;folder.mkdir()
   signatures={'private-ctor.inc':'SharedStatePrivate(RGSSThreadData *threadData)','private-dtor.inc':'~SharedStatePrivate()','state-ctor.inc':'SharedState::SharedState(RGSSThreadData *threadData)','state-dtor.inc':'SharedState::~SharedState()','init.inc':'void SharedState::initInstance(RGSSThreadData *threadData)','fini.inc':'void SharedState::finiInstance()'}
   extracts={name:extractor.function(source,sig)for name,sig in signatures.items()}
   extracts['font-ctor.inc']=extractor.function(font,'Font::Font(const std::vector<std::string> *names,');extracts['font-dtor.inc']=extractor.function(font,'Font::~Font()')
   private=source.index('struct SharedStatePrivate');opening=source.index('{',private);ending=source.index('SharedStatePrivate(RGSSThreadData *threadData)',opening);extracts['private-members.inc']=source[opening+1:ending]
   declarations=[]
   for pattern in [r'^SharedState \*SharedState::instance[^\n]*;',r'^int SharedState::rgssVersion[^\n]*;',r'^static GlobalIBO \*_globalIBO[^\n]*;']:
    matches=re.findall(pattern,source,re.M);assert len(matches)==1,'actual global declaration missing';declarations+=matches
   extracts['globals.inc']='\n'.join(declarations)+'\n'
   assert default_fields(extracts['private-ctor.inc']),'real private ctor must explicitly initialize defaultFont/screen'
   for name,text in extracts.items():(folder/name).write_text(text+'\n')
   shutil.copy2(FIX,folder/'fixture.cpp');shutil.copy2(ROOT/'ThirdParty'/engine/'src/util/exception.h',folder/'exception.h');shutil.copy2(ROOT/'ThirdParty/mkxp-z-apple-mobile/src/memory_budget.h',folder/'memory_budget.h')
   for mode,flags in [('plain',[]),('asan-ubsan',['-fsanitize=address,undefined','-fno-sanitize-recover=all'])]:
    binary=folder/('sharedstate-'+mode);r=call(['xcrun','clang++','-std=c++14','-O1','-g','-Wall','-Wextra','-Werror','-fno-omit-frame-pointer','-I'+str(folder),folder/'fixture.cpp','-o',binary]+flags,'build-'+engine+'-'+mode);r.update(kind='build',engine=engine,mode=mode,pass_=r['exit']==0 and not r['timeout']);r['pass']=r.pop('pass_')
    if not r['pass']:raise RuntimeError('Build failed '+engine+' '+mode)
    r['binarySHA256']=sha(binary);env=dict(os.environ,ASAN_OPTIONS='detect_leaks=0:halt_on_error=1',UBSAN_OPTIONS='halt_on_error=1')
    for case in cases:
     r=call([binary,case],engine+'-'+mode+'-'+case.replace(':','-'),env);r.update(kind='case',engine=engine,mode=mode,case=case,pass_=r['exit']==0 and not r['timeout'] and Path(r['stdout']).read_text()=='PASS '+case+'\n');r['pass']=r.pop('pass_');print(engine,mode,case,r['pass'],flush=True)
     if not r['pass']:raise RuntimeError('First case failure '+engine+' '+case)
   for missing in ['screen(nullptr)','defaultFont(nullptr)']:
    original=extracts['private-ctor.inc'];control=original.replace(missing+',','');r={'kind':'structural-negative','engine':engine,'control':'remove-'+missing,'expectedFailure':True,'pass':not default_fields(control)};records.append(r);(folder/('remove-'+missing.split('(')[0]+'-negative.diff')).write_text(''.join(difflib.unified_diff(original.splitlines(True),control.splitlines(True),fromfile='exact-private-ctor',tofile='reconstructed-missing-null')))
    if not r['pass']:raise RuntimeError('Structural negative not discriminant')
   for name,target in [('guard-after-mutations','double-init-preserved'),('font-before-state','success-double-fini')]:
    neg=folder/name;shutil.copytree(folder,neg,ignore=shutil.ignore_patterns('guard-after-mutations','font-before-state','sharedstate-*'))
    if name=='guard-after-mutations':
     original=extracts['init.inc'];pattern=r'\tif \(instance \|\| _globalIBO\)\n\t\tthrow Exception\([^;]*;';match=re.search(pattern,original);assert match;guard=match.group();changed=original[:match.start()]+original[match.end():];anchor='rgssVersion = threadData->config.rgssVersion;';assert changed.count(anchor)==1;changed=changed.replace(anchor,anchor+'\n'+guard);targetFile='init.inc'
    else:
     original=extracts['fini.inc'];assert original.count('delete defaultFont;')==1;changed=original.replace('delete defaultFont;','').replace('delete instance;','delete defaultFont;\n\tdelete instance;');targetFile='fini.inc'
    (neg/targetFile).write_text(changed+'\n');(neg/'control.diff').write_text(''.join(difflib.unified_diff(original.splitlines(True),changed.splitlines(True),fromfile='exact',tofile='reconstructed-'+name)))
    binary=neg/'negative';r=call(['xcrun','clang++','-std=c++14','-O1','-g','-I'+str(neg),neg/'fixture.cpp','-o',binary],'build-'+engine+'-'+name);r.update(kind='negative-build',pass_=r['exit']==0);r['pass']=r.pop('pass_');assert r['pass'],'Negative compile'
    r=call([binary,target],engine+'-'+name);message='double init mutated globals'if name=='guard-after-mutations'else'font must follow state and precede IBO';r.update(kind='behavioral-negative',engine=engine,control=name,expectedFailure=True,pass_=r['exit']==2 and message in Path(r['stderr']).read_text());r['pass']=r.pop('pass_');assert r['pass'],'Negative failed to discriminate'
 except Exception as e:failure=repr(e)
 unchanged={p:{'before':h,'after':sha(Path(p)),'unchanged':sha(Path(p))==h}for p,h in pins.items()};passed=not failure and all(v['unchanged']for v in unchanged.values())
 (out/'receipt.json').write_text(json.dumps({'status':'pass'if passed else'fail','failure':failure,'cases':cases,'records':records,'inputs':unchanged,'scope':__doc__,'limits':['Extracted methods/ctor lists real; dependency classes/operators stubbed explicitly','SharedStatePrivate.init and GL/audio/font/filesystem native bodies not executed','Font ctor/dtor exact but FontPrivate name assignment/lookup are fault-injecting stubs','Class-specific new/delete counts/failures test-only','No app/MRI/SDL/GL/TTF/game/device/simulator execution','Structural negatives never read uninitialized pointers; behavioral negatives stop before unsafe disposal','ASan/UBSan for fixture/extracted code; LeakSanitizer disabled']},indent=2)+'\n');print(out/'receipt.json');return 0 if passed else 1
if __name__=='__main__':raise SystemExit(main())
