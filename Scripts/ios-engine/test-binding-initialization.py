#!/usr/bin/env python3
"""Real Homebrew MRI with exact RbData methods and binding-data-owner header; no app/native engine."""
import argparse,difflib,hashlib,importlib.util,json,os,re,shutil,subprocess
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
FIX=ROOT/'Tests/Fixtures/NativeBindingInitialization/host.cpp'
EXTRACTOR=Path(__file__).with_name('test-resource-disposal.py')
spec=importlib.util.spec_from_file_location('resource_extractor',EXTRACTOR);extractor=importlib.util.module_from_spec(spec);spec.loader.exec_module(extractor)
OWNER=ROOT/'ThirdParty/mkxp-z-apple-mobile/binding/binding-data-owner.h'
SESSION_PATCH=ROOT/'Scripts/Support/isolated-mri-prototype/app/session-app.patch'
BINDING_REL='ThirdParty/mkxp-z-apple-mobile/binding/binding-mri.cpp'

def patched_binding(work):
 # mriInitializeSessionBindings() only exists once session-app.patch is
 # applied; rebuild that file from the pinned patch instead of a stale stage.
 target=work/BINDING_REL;target.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(ROOT/BINDING_REL,target)
 subprocess.run(['git','apply','--include='+BINDING_REL,str(SESSION_PATCH)],cwd=work,check=True,capture_output=True)
 return target

def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def constructor(source):
 # The generic extractor's first-brace rule is not suitable for exc{} in the
 # initializer list. Match the exact current signature, then the method body.
 signature='RbData::RbData() noexcept : exc{}, buttoncodeHash(Qnil)'
 start=source.index(signature);assert source.count(signature)==1
 tail=source[start+len(signature):]
 body=extractor.function('void constructor_body()'+tail,'void constructor_body()')
 return signature+body[len('void constructor_body()'):]

def main():
 ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--output',type=Path,required=True);ap.add_argument('--ruby',type=Path,default=Path('/opt/homebrew/opt/ruby/bin/ruby'));a=ap.parse_args();out=a.output.resolve()
 if out.exists():ap.error('Unique output required')
 out.mkdir(parents=True);STAGE=patched_binding(out/'session-stage');engines=['mkxp-z-apple-mobile','mkxp-z'];paths=[FIX,EXTRACTOR,Path(__file__).resolve(),OWNER,SESSION_PATCH,STAGE]
 for e in engines:paths += [ROOT/'ThirdParty'/e/'binding/binding-util.cpp',ROOT/'ThirdParty'/e/'binding/binding-util.h',ROOT/'ThirdParty'/e/'src/util/exception.h']
 pins={str(p):sha(p)for p in paths};frozen=out/'frozen';frozen.mkdir();copies={}
 for i,p in enumerate(paths):copies[p]=frozen/(str(i)+'-'+p.name);shutil.copy2(p,copies[p])
 records=[];failure=None;cases=['ctor-pure','allocation-failure','success-rgss1','success-rgss3','register-1','register-7','register-12']
 cases += ['class-'+name for name in ['MKXPError','PHYSFSError','SDLError','RGSSError','Reset','Hangup','RGSSReset']]
 cases += ['native-engine','native-std','native-unknown','incomplete-owner','gc-sentinels','host-replaced','binding-replaced']
 def call(cmd,label,env=None):
  try:p=subprocess.run(list(map(str,cmd)),capture_output=True,timeout=20,env=env);so,se,code,timed=p.stdout,p.stderr,p.returncode,False
  except subprocess.TimeoutExpired as e:so,se,code,timed=e.stdout or b'',e.stderr or b'',None,True
  sop=out/(label+'.stdout.txt');sep=out/(label+'.stderr.txt');sop.write_bytes(so);sep.write_bytes(se);r={'command':list(map(str,cmd)),'exit':code,'timeout':timed,'stdout':str(sop),'stderr':str(sep),'stdoutSHA256':sha(sop),'stderrSHA256':sha(sep)};records.append(r);return r
 try:
  r=call([a.ruby,'-rrbconfig','-rjson','-e',"puts JSON.generate(RbConfig::CONFIG.slice('rubyhdrdir','rubyarchhdrdir','libdir','LIBRUBYARG_SHARED').merge('version'=>RUBY_VERSION))"],'ruby-config');r.update(kind='configuration',**{'pass':r['exit']==0});assert r['pass'],'Ruby config failed';config=json.loads(Path(r['stdout']).read_text())
  (out/'ruby-configuration.json').write_text(json.dumps(config,indent=2)+'\n')
  (out/'real-session-initializer-not-compiled.inc').write_text(extractor.function(copies[STAGE].read_text(),'static void mriInitializeSessionBindings()')+'\n')
  for engine in engines:
   source=copies[ROOT/'ThirdParty'/engine/'binding/binding-util.cpp'].read_text();header=copies[ROOT/'ThirdParty'/engine/'binding/binding-util.h'].read_text();folder=out/engine;folder.mkdir()
   enum=extractor.function(header,'enum RbException')+';';decl=extractor.function(header,'struct RbData')+';'
   declarations=decl[:-2]+'''\n    // Test-only allocation accounting; source fields and ctor declarations unchanged.
    static void *operator new(size_t n){return fixture::allocate(n);}
    static void operator delete(void*p) noexcept {fixture::release(p);}
};'''
   hasHangup='rb_define_class("Hangup", rb_eException)' in source
   (folder/'binding-util.h').write_text('#pragma once\n#include <ruby.h>\n#define FIXTURE_HAS_HANGUP '+str(int(hasHangup))+'\n'+enum+'\n'+declarations+'\n')
   (folder/'rbdata-declaration-exact.inc').write_text(decl+'\n');(folder/'allocation-instrumentation.diff').write_text(''.join(difflib.unified_diff(decl.splitlines(True),declarations.splitlines(True),fromfile='exact-RbData',tofile='fixture-allocation-accounting')))
   custom=re.search(r'struct \{\n  RbException id;\n  const char \*name;\n\} static customExc\[\] = \{[\s\S]*?\};',source);assert custom,'actual customExc missing'
   ctor=constructor(source);methods=[custom.group(),ctor,extractor.function(source,'void RbData::initializeRubyObjects()'),extractor.function(source,'RbData::~RbData()')]
   (folder/'rbdata.inc').write_text('\n\n'.join(methods)+'\n')
   (folder/'sharedstate.h').write_text('''#pragma once
class SharedState {
 void *data_=nullptr;
public:
 static SharedState *instance;
 void *bindingData(){return data_;}
 void setBindingData(void*data){data_=data;if(data)++fixture::published;else++fixture::cleared;}
};
''')
   shutil.copy2(copies[OWNER],folder/'binding-data-owner.h');shutil.copy2(copies[FIX],folder/'host.cpp');shutil.copy2(copies[ROOT/'ThirdParty'/engine/'src/util/exception.h'],folder/'exception.h')
   compileBase=['xcrun','clang++','-std=c++14','-O1','-g','-Wall','-Wextra','-fno-omit-frame-pointer','-I'+config['rubyhdrdir'],'-I'+config['rubyarchhdrdir'],'-I'+str(folder),folder/'host.cpp','-L'+config['libdir'],*config['LIBRUBYARG_SHARED'].split(),'-Wl,-rpath,'+config['libdir']]
   for mode,flags in [('plain',[]),('asan-ubsan',['-fsanitize=address,undefined','-fno-sanitize-recover=all'])]:
    binary=folder/('binding-init-'+mode);r=call(compileBase+flags+['-o',binary],'build-'+engine+'-'+mode);r.update(kind='build',engine=engine,mode=mode,**{'pass':r['exit']==0 and not r['timeout']})
    if not r['pass']:raise RuntimeError('Build failed '+engine+' '+mode)
    r['binarySHA256']=sha(binary);env=dict(os.environ,ASAN_OPTIONS='detect_leaks=0:halt_on_error=1',UBSAN_OPTIONS='halt_on_error=1')
    for case in cases:
     if case=='class-Hangup' and not hasHangup:continue
     r=call([binary,case],engine+'-'+mode+'-'+case,env);r.update(kind='case',engine=engine,mode=mode,case=case,**{'pass':r['exit']==0 and not r['timeout'] and Path(r['stdout']).read_text()=='PASS '+case+'\n'});print(engine,mode,case,r['pass'],flush=True)
     if not r['pass']:raise RuntimeError('First case failure '+engine+' '+mode+' '+case)
   neg=folder/'negative-constructor-api';neg.mkdir()
   for p in folder.iterdir():
    if p.is_file() and p.suffix in ['.h','.inc','.cpp']:shutil.copy2(p,neg/p.name)
   old='\n\n'.join(methods)+'\n';changed=old.replace(ctor,ctor.replace('buttoncodeHash(Qnil) {','buttoncodeHash(Qnil) {\n  rb_define_class("UnsafeCtorProbe", rb_eException);',1),1);assert changed!=old
   (neg/'rbdata.inc').write_text(changed);(neg/'control.diff').write_text(''.join(difflib.unified_diff(old.splitlines(True),changed.splitlines(True),fromfile='exact-current-methods',tofile='reconstructed-Ruby-API-in-constructor')))
   binary=neg/'negative';args=[str(x).replace(str(folder/'host.cpp'),str(neg/'host.cpp')).replace('-I'+str(folder),'-I'+str(neg))for x in compileBase]
   r=call(args+['-o',binary],'build-'+engine+'-negative');r.update(kind='negative-build',engine=engine,**{'pass':r['exit']==0});assert r['pass'],'Negative build failed'
   r=call([binary,'negative-constructor-api'],engine+'-negative-constructor-api');r.update(kind='behavioral-negative',engine=engine,expectedFailure=True,**{'pass':r['exit']==88 and not r['timeout'] and 'EXPECTED_FAILURE Ruby API before VM/publication' in Path(r['stderr']).read_text()});assert r['pass'],'Negative did not discriminate'
 except Exception as e:failure=repr(e)
 unchanged={p:{'before':h,'after':sha(Path(p)),'unchanged':sha(Path(p))==h}for p,h in pins.items()};passed=not failure and all(v['unchanged']for v in unchanged.values())
 receipt={'status':'pass'if passed else'fail','failure':failure,'cases':cases,'records':records,'inputs':unchanged,'scope':__doc__,'limits':['Homebrew MRI 3.4 real, not private MRI 1.8/1.9/3.1 or full binding initialization','Real rb_gc_register_address/rb_define_class invoked behind test-only failure wrappers','SharedState and authoritative cleanup query explicit stubs; query set true only after real ruby_cleanup','Exact fields/methods and actual owner header; class-specific new/delete only test accounting','Incomplete/native owner data rescued only by fixture after VM death; production recovery not inferred','GC.start/compact/verify run; movement of every particular object not asserted','ASan/UBSan covers harness/extracted C++; Homebrew libruby not sanitizer-instrumented; LeakSanitizer disabled','Negative reconstructed call rejected before Ruby API while no VM; no forced crash or original binary claim']}
 (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print(out/'receipt.json');return 0 if passed else 1
if __name__=='__main__':raise SystemExit(main())
