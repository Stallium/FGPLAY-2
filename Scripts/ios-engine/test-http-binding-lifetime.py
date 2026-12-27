#!/usr/bin/env python3
"""Exact real HTTP binding slice + Homebrew MRI + fake network; no network traffic."""
import argparse,hashlib,json,os,shutil,subprocess
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
FIX=ROOT/'Tests/Fixtures/NativeHTTPBinding'
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def main():
 ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--output',type=Path,required=True);ap.add_argument('--ruby',type=Path,default=Path('/opt/homebrew/opt/ruby/bin/ruby'));ap.add_argument('--prepare-only',action='store_true');ap.add_argument('--sanitizers',action='store_true');ap.add_argument('--control-nogvl-response',action='store_true');a=ap.parse_args();out=a.output.resolve()
 if out.exists():ap.error('Unique output required')
 out.mkdir(parents=True);sources={e:ROOT/'ThirdParty'/e/'binding/http-binding.cpp'for e in ['mkxp-z-apple-mobile','mkxp-z']}
 paths=list(sources.values())+[ROOT/'ThirdParty/mkxp-z-apple-mobile/src/util/exception.h',ROOT/'ThirdParty/mkxp-z-apple-mobile/binding/binding-util.h']+list(FIX.glob('*'))+[Path(__file__).resolve()];pins={str(p):sha(p)for p in paths};frozen=out/'frozen';frozen.mkdir()
 for i,p in enumerate(paths):shutil.copy2(p,frozen/(str(i)+'-'+p.name))
 records=[];failure=None
 def call(cmd,name,env=None):
  en=os.environ.copy();en.update(env or {});en.pop('RUBYOPT',None);en.pop('RUBYLIB',None)
  try:p=subprocess.run(list(map(str,cmd)),capture_output=True,timeout=20,env=en);so,se,code,timed=p.stdout,p.stderr,p.returncode,False
  except subprocess.TimeoutExpired as e:so,se,code,timed=e.stdout or b'',e.stderr or b'',None,True
  sop=out/(name+'.stdout.txt');sep=out/(name+'.stderr.txt');sop.write_bytes(so);sep.write_bytes(se)
  r={'command':list(map(str,cmd)),'exit':code,'timeout':timed,'stdout':str(sop),'stderr':str(sep)};records.append(r);return r
 try:
  config=call([a.ruby,'-rrbconfig','-rjson','-e','puts JSON.generate(RbConfig::CONFIG.select { |k,v| %w[rubyhdrdir rubyarchhdrdir libdir LIBRUBYARG_SHARED].include?(k) })'],'ruby-config');assert config['exit']==0
  cfg=json.loads(Path(config['stdout']).read_text())
  cases=[]
  for method in ['get','post','post_body']:
   kinds=['normal','mutate','raise','kill','engine','std','unknown','ruby_response','ruby_response_body','ruby_response_header','bad_alloc','reject-nul-path','reject-nul-header','coerce-path','coerce-header-key','coerce-header-value']
   if method=='post':kinds+=['coerce-data-key','coerce-data-value','form-nul','invalid-redirect']
   if method=='post_body':kinds+=['coerce-body','coerce-ctype','body-nul','reject-nul-ctype']
   if method=='get':kinds+=['invalid-redirect']
   cases += [method+':'+k for k in kinds]
  if a.control_nogvl_response:cases=['get:normal']
  for engine,src in sources.items():
   folder=out/engine;folder.mkdir();text=src.read_text();begin=text.index('VALUE stringMap2hash(');end=text.index('VALUE json2rb(');raw=text[begin:end];(folder/'http-exact-source.inc').write_text(raw);hook='\n    static void *operator new(size_t n){void *p=std::malloc(n);if(!p)throw std::bad_alloc();++fixture::transactions;return p;}\n    static void operator delete(void *p) noexcept {if(p){--fixture::transactions;std::free(p);}}\n';instrumented=raw.replace('struct HTTPTransaction {','struct HTTPTransaction {'+hook);assert instrumented!=raw;
   if a.control_nogvl_response:
    start=instrumented.index('static void *performHTTPRequest(');end=instrumented.index('static VALUE runHTTPTransaction(',start);native=instrumented[start:end];anchor='        }\n    } catch (...) {';assert native.count(anchor)==1;changed=native.replace(anchor,'        }\n        (void)formResponse(*transaction->response); // reconstructed test control\n    } catch (...) {');controlled=instrumented[:start]+changed+instrumented[end:];(folder/'nogvl-response-control.diff').write_text(''.join(__import__('difflib').unified_diff(instrumented.splitlines(True),controlled.splitlines(True),fromfile='positive-instrumented',tofile='reconstructed-response-inside-noGVL')));instrumented=controlled
   (folder/'http-extracted.inc').write_text(instrumented);(folder/'transaction-test-only.diff').write_text(__import__('difflib').unified_diff(raw.splitlines(True),instrumented.splitlines(True)).__iter__().__str__() if False else ''.join(__import__('difflib').unified_diff(raw.splitlines(True),instrumented.splitlines(True),fromfile='exact',tofile='test-only-allocation-counter')));util=paths[3].read_text();eb=util.index('enum RbException {');ee=util.index('};',eb)+2;(folder/'rb-exception.inc').write_text(util[eb:ee]);shutil.copy2(FIX/'backend.h',folder/'backend.h');shutil.copy2(FIX/'extension.cpp',folder/'extension.cpp');shutil.copy2(paths[2],folder/'exception.h')
   if a.prepare_only:continue
   for mode in (['plain','asan-ubsan']if a.sanitizers and not a.control_nogvl_response else['plain']):
    modefolder=folder/mode;modefolder.mkdir();bundle=modefolder/'http_fixture.bundle';cmd=['xcrun','clang++','-std=c++14','-O1','-g','-fPIC','-fvisibility=hidden','-bundle','-undefined','dynamic_lookup','-I'+cfg['rubyhdrdir'],'-I'+cfg['rubyarchhdrdir'],'-I'+str(folder),folder/'extension.cpp','-o',bundle]
    if a.control_nogvl_response:cmd+=['-DHTTP_FIXTURE_NEGATIVE=1']
    env={}
    if mode=='asan-ubsan':
     cmd+=['-fsanitize=address,undefined','-fno-sanitize-recover=all','-fno-omit-frame-pointer'];asan=subprocess.check_output(['xcrun','clang++','-print-file-name=libclang_rt.asan_osx_dynamic.dylib'],text=True).strip();assert Path(asan).is_file();env={'DYLD_INSERT_LIBRARIES':asan,'ASAN_OPTIONS':'detect_leaks=0:halt_on_error=1','UBSAN_OPTIONS':'halt_on_error=1'}
    r=call(cmd,'build-'+engine+'-'+mode);r['kind']='build';r['pass']=r['exit']==0 and not r['timeout'];assert r['pass'],'compile failed'
    r['binarySHA256']=sha(bundle)
    for case in cases:
     r=call([a.ruby,FIX/'cases.rb',bundle,case],engine+'-'+mode+'-'+case.replace(':','-'),env);r.update(kind='case',case=case,engine=engine,mode=mode);r['expectedFailure']=a.control_nogvl_response;r['pass']=(r['exit']==86 and Path(r['stderr']).read_text()=='EXPECTED_FAILURE Ruby response API requires GVL\n')if a.control_nogvl_response else (r['exit']==0 and not r['timeout'] and Path(r['stdout']).read_text()=='PASS '+case+'\n');print(engine,case,r['pass'],flush=True)
     if not r['pass']:raise RuntimeError('First failure '+engine+' '+case)
 except Exception as e:failure=repr(e)
 unchanged={p:{'before':h,'after':sha(Path(p)),'unchanged':h==sha(Path(p))}for p,h in pins.items()};passed=not failure and all(v['unchanged']for v in unchanged.values())
 receipt={'status':('prepared'if a.prepare_only else'pass')if passed else'fail','failure':failure,'controlReconstructedNoGVLResponse':a.control_nogvl_response,'inputs':unchanged,'records':records,'cases':cases if 'cases'in locals()else[],'scope':__doc__,'limits':['Real Homebrew MRI 3.4; no bundled MRI18/19/31 or app binding claim','Backend HTTP fake; no cpp-httplib/OpenSSL/network exercised','Exact source slice; binding-util guards/string helpers are explicit shims','Prepared-only does not compile or execute binding','Counts request/response and test-only class-specific transaction new/delete; no ownership logic changed']}
 (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print(out/'receipt.json');return 0 if passed else 1
if __name__=='__main__':raise SystemExit(main())
