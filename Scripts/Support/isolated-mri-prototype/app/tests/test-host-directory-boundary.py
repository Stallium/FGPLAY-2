#!/usr/bin/env python3
"""Compile exact patched EngineHost boundary methods with real header and explicit lifecycle stubs."""
import argparse,datetime,hashlib,json,re,subprocess,sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[5];APP=ROOT/'Scripts/Support/isolated-mri-prototype/app'
HEADER=APP/'host-directory.h';SOURCE=Path(__file__).with_name('host-directory-boundary-host.cpp')
CASES=['resources-not-shut','rgss-active','vm-denied','fully-shutdown','init-no-capture']
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def extract(text,start):
 at=text.index(start);begin=text.index('{',at);depth=0;state='code';i=begin
 while i<len(text):
  c=text[i];n=text[i:i+2]
  if state=='line':
   if c=='\n':state='code'
  elif state=='block':
   if n=='*/':state='code';i+=1
  elif state in ('string','char'):
   if c=='\\':i+=1
   elif c==('"' if state=='string' else "'"):state='code'
  else:
   if n=='//':state='line';i+=1
   elif n=='/*':state='block';i+=1
   elif c=='"':state='string'
   elif c=="'":state='char'
   elif c=='{':depth+=1
   elif c=='}':
    depth-=1
    if depth==0:return text[at:i+1]
  i+=1
 raise RuntimeError('Unterminated function '+start)
def main():
 parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--workdir',type=Path,required=True);parser.add_argument('--patched-main',type=Path,required=True);args=parser.parse_args()
 out=args.workdir.resolve();out.mkdir(parents=True,exist_ok=False);frozen=out/'frozen';frozen.mkdir();main=args.patched_main.resolve()
 inputs=[main,HEADER,SOURCE,Path(__file__).resolve()];pins={str(p):sha(p) for p in inputs}
 for p in inputs:(frozen/p.name).write_bytes(p.read_bytes())
 text=main.read_text();restore=extract(text,'void EngineHost::restoreHostDirectory() noexcept');complete=extract(text,'static void completeEngineHostTeardown(EngineHost &host) noexcept')
 exact=restore+'\n\n'+complete+'\n';assert restore in text and complete in text
 (frozen/'boundary-methods-exact.inc').write_text(exact)
 no_resource=exact.replace('resourcesShutdown_ && rgssQuiescent &&','rgssQuiescent &&',1);assert no_resource!=exact
 assert exact.count('  host.restoreHostDirectory();')==1 and exact.count('  mkxp_setEngineTeardownCompleted();')==1
 callback_first=exact.replace('  host.restoreHostDirectory();','  mkxp_setEngineTeardownCompleted();\n  host.restoreHostDirectory();',1)
 # Remove the original trailing callback only; the earlier inserted one stays.
 end=callback_first.rindex('  mkxp_setEngineTeardownCompleted();');callback_first=callback_first[:end]+callback_first[end:].replace('  mkxp_setEngineTeardownCompleted();','',1)
 assert callback_first.count('  mkxp_setEngineTeardownCompleted();')==1
 variants=[('exact',exact,CASES,0),('negative-no-resources-flag',no_resource,['resources-not-shut'],1),('negative-callback-first',callback_first,['fully-shutdown'],1)]
 results=[];extractions=[]
 for mode,methods,cases,expected in variants:
  folder=out/mode;folder.mkdir();inc=folder/'boundary-methods.inc';inc.write_text(methods);extractions.append({'mode':mode,'methodsSHA256':sha(inc),'expectedCaseExitCode':expected,'mutation':'none, extracted verbatim' if mode=='exact' else ('remove resourcesShutdown_ conjunct only' if mode=='negative-no-resources-flag' else 'move callback before restore only')})
  for variant,flags in [('plain',[]),('asan-ubsan',['-fsanitize=address,undefined','-fno-sanitize-recover=all','-fno-omit-frame-pointer'])]:
   binary=folder/('boundary-'+variant);cmd=['xcrun','clang++','-std=c++14','-Wall','-Wextra','-Werror',*flags,'-I',str(folder),'-I',str(APP),str(SOURCE),'-o',str(binary)]
   c=subprocess.run(cmd,capture_output=True,text=True,timeout=30);(folder/(variant+'-build.stdout')).write_text(c.stdout);(folder/(variant+'-build.stderr')).write_text(c.stderr);results.append({'kind':'build','mode':mode,'variant':variant,'exitCode':c.returncode,'passed':c.returncode==0,'command':cmd})
   if c.returncode:continue
   for case in cases:
    work=folder/(variant+'-'+case);work.mkdir();cmd=[str(binary),case,str(work)];c=subprocess.run(cmd,capture_output=True,text=True,timeout=10);(work/'stdout.log').write_text(c.stdout);(work/'stderr.log').write_text(c.stderr)
    clean=not any(x in c.stderr for x in ['ERROR: AddressSanitizer','runtime error:','ERROR: LeakSanitizer']);results.append({'kind':'case','mode':mode,'variant':variant,'case':case,'exitCode':c.returncode,'expectedExitCode':expected,'passed':c.returncode==expected and clean and 'OBSERVED case=' in c.stderr,'sanitizerClean':clean,'command':cmd,'stdout':str((work/'stdout.log').relative_to(out)),'stderr':str((work/'stderr.log').relative_to(out))})
 stable=all(sha(p)==pins[str(p)] for p in inputs);r={'timeUTC':datetime.datetime.now(datetime.timezone.utc).isoformat(),'pins':pins,'sourceStable':stable,'extractor':'Exact function byte spans with lexical comment/string-aware brace scanning','extractions':extractions,'results':results,'allExpectedOutcomes':stable and all(x['passed'] for x in results),'realCompiledFunctionNames':['EngineHost::restoreHostDirectory','completeEngineHostTeardown'],'realHeader':str(HEADER),'stubbedInterfaces':['EngineHost data layout/minimal class','shutdown resources+SDL completion','dispatcher and main-thread predicate','VM eligibility predicate','quarantine/error/callback bridge'],'engineHostIntegrationExecuted':False,'appGameSimDeviceUIExecuted':False,'productionAcceptance':False}
 (out/'receipt.json').write_text(json.dumps(r,indent=2)+'\n');print(json.dumps({'allExpectedOutcomes':r['allExpectedOutcomes'],'cases':sum(x['kind']=='case' for x in results),'sourceStable':stable,'evidence':str(out)},indent=2));return 0 if r['allExpectedOutcomes'] else 1
if __name__=='__main__':sys.exit(main())
