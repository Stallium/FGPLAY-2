#!/usr/bin/env python3
"""Pure simulator MRI ENV runner, new explicit environment API, never games/apps."""
import argparse,hashlib,json,os,platform,re,shutil,signal,subprocess,time
from pathlib import Path
HERE=Path(__file__).resolve().parent
CASES=['select-normal','select-clear','select-refill','select-nested','each-exception','each-break','each-refill','coerce-key','coerce-value','coerce-nested-get','gc-finalizer','bulk-invalid','legacy-return','bounded-stress']
SIMULATOR='F4AA533F-B05E-4326-B1FC-37AEBF751939'
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def call(command,base,timeout=30,env=None):
 start=time.monotonic();proc=subprocess.Popen([str(x) for x in command],stdout=subprocess.PIPE,stderr=subprocess.PIPE,start_new_session=True,env=env)
 timed=False
 try:stdout,stderr=proc.communicate(timeout=timeout)
 except subprocess.TimeoutExpired:
  timed=True;os.killpg(proc.pid,signal.SIGKILL);stdout,stderr=proc.communicate()
 base.with_suffix('.stdout.txt').write_bytes(stdout);base.with_suffix('.stderr.txt').write_bytes(stderr)
 return {'command':[str(x) for x in command],'exit_code':proc.returncode,'timeout':timed,'seconds':round(time.monotonic()-start,3),'stdout':str(base.with_suffix('.stdout.txt')),'stderr':str(base.with_suffix('.stderr.txt'))}
def inspect(result,reentry):
 text=Path(result['stdout']).read_text(errors='replace')
 diagnostics=text+'\n'+Path(result['stderr']).read_text(errors='replace')
 result['duplicate_warnings']=re.findall(r'^.*(?:already initialized constant|already registered|duplicate).*$',diagnostics,re.M|re.I)
 result['checks']=dict(re.findall(r'^ENV_CHECK (\S+) (PASS|FAIL)$',text,re.M))
 result['properties']=dict(re.findall(r'^PROPERTY (\S+)=(true|false)$',text,re.M))
 result['unloads']=re.findall(r'^UNLOAD cycle=(\d+) dlclose=0 noLoad=0 rubyImages=0$',text,re.M)
 result['resource_gates']=re.findall(r'^RESOURCE_GATE cycle=(\d+) clean=(\d+) .+$',text,re.M)
 result['signal_gates']=re.findall(r'^HOST_SIGNAL_CONTEXT_GATE stage=(\S+) clean=(\d+) .+$',text,re.M)
 result['host_gates']=re.findall(r'^HOST_ENV_GATE stage=(\S+) clean=(\d+)$',text,re.M)
 result['evals']=re.findall(r'^ENV_EVAL stage=(\S+) state=(\d+)$',text,re.M)
 result['initializations']=re.findall(r'^PRIVATE_ENV_INIT result=0 callerCopyReleased=1$',text,re.M)
 result['coverage']=re.findall(r'^COVERAGE (.+)$',text,re.M)
 result['resources']=[dict(field.split('=',1) for field in line.split()) for line in re.findall(r'^RESOURCE (.+)$',text,re.M)]
 result['oracle']=re.findall(r'^ENV_ORACLE (.+)$',text,re.M)
 expected_stages={'fixture-loaded','capture-A','interleave-A','assign','delete','fetch','enumeration','update','clear','replace','validation','retention','check-B','pre-cleanup-GC'}
 if reentry:expected_stages|={'reentry-loaded','reentry-case'}
 good=result['exit_code']==0 and not result['timeout'] and not result['duplicate_warnings'] and bool(re.search(r'^ENV_RESULT PASS ',text,re.M))
 good=good and result['unloads']==['0','1'] and len(result['initializations'])==2
 good=good and len(result['resource_gates'])==2 and all(v=='1' for _,v in result['resource_gates'])
 good=good and len(result['signal_gates'])==4 and all(v=='1' for _,v in result['signal_gates'])
 good=good and bool(result['host_gates']) and all(v=='1' for _,v in result['host_gates'])
 good=good and expected_stages<={s for s,_ in result['evals']} and all(v=='0' for _,v in result['evals'])
 good=good and len(result['checks'])>=40 and all(v=='PASS' for v in result['checks'].values()) and all(v=='true' for v in result['properties'].values())
 if reentry:
  good=good and 'CASE_COMPLETE '+reentry in text and bool(result['properties'])
  if reentry=='gc-finalizer':good=good and 'finalizer=exercised' in result['coverage']
 result['pass']=bool(good);return result

def main():
 parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--build-receipt',required=True,type=Path);parser.add_argument('--output',required=True,type=Path);parser.add_argument('--simulator',default=SIMULATOR);parser.add_argument('--variants',nargs='+',choices=['18','19','31'],default=['18','19','31']);parser.add_argument('--fixture',type=Path,default=HERE/'env-future.rb');parser.add_argument('--reentry',action='store_true',help='requires coordinated approval for this exact built core; after selected semantics pass');args=parser.parse_args()
 if args.simulator!=SIMULATOR:parser.error('Only assigned pure simulator is allowed')
 out=args.output.resolve()
 if out.exists():parser.error('Output exists, refusing overwrite')
 out.mkdir(parents=True);frozen=out/'frozen';frozen.mkdir();buildpath=args.build_receipt.resolve();build=json.loads(buildpath.read_text())
 if build.get('status')!='built' or build.get('platform')!='iphonesimulator' or not set(args.variants)<=set(build.get('results',{})):parser.error('Built simulator receipt must include every selected version')
 shutil.copy2(buildpath,frozen/'core-build-receipt.json');inputs={str(buildpath):sha(buildpath)};pins=[]
 sources=[HERE.parent/'environment-fixture-host.c',HERE.parent/'mri-fixture-host.c',args.fixture.resolve(),HERE.parent/'env-reentry/fixture.rb',Path(__file__).resolve()]
 for source in sources:
  name='env-future.rb' if source==args.fixture.resolve() else ('env-reentry.rb' if source.parent.name=='env-reentry' else source.name)
  shutil.copy2(source,frozen/name);inputs[str(source)]=sha(source)
 for name,expected in build['inputSHA256'].items():
  source=buildpath.parent/'inputs'/name;inputs[str(source)]=sha(source);pins.append({'path':str(source),'expected':expected,'actual':sha(source),'pass':sha(source)==expected})
 for version,record in build['results'].items():
  lib=Path(record['dylib']);inputs[str(lib)]=sha(lib);pins.append({'path':str(lib),'expected':record['dylibSHA256'],'actual':sha(lib),'pass':sha(lib)==record['dylibSHA256']})
 if not all(p['pass'] for p in pins):parser.error('Core frozen input/library pin mismatch')
 host=out/'environment-fixture-host';target=platform.machine()+'-apple-ios18.0-simulator'
 compilation=call(['xcrun','--sdk','iphonesimulator','clang','-target',target,'-g','-O0','-Wall','-Wextra',frozen/'environment-fixture-host.c','-o',host],out/'host-build')
 if compilation['exit_code']!=0 or compilation['timeout']:
  (out/'receipt.json').write_text(json.dumps({'status':'compile-failed','build':compilation},indent=2)+'\n');return 1
 inventory=json.loads(subprocess.check_output(['xcrun','simctl','list','devices','-j']))
 device=next(x for group in inventory['devices'].values() for x in group if x['udid']==args.simulator)
 if device['state']!='Shutdown':parser.error('Assigned simulator must initially be Shutdown; do not take over another owner')
 simcalls=[];records=[];booted=False
 try:
  boot=call(['xcrun','simctl','boot',args.simulator],out/'simulator-boot');simcalls.append(boot);booted=boot['exit_code']==0
  if not booted:raise RuntimeError('Simulator boot failed')
  wait=call(['xcrun','simctl','bootstatus',args.simulator,'-b'],out/'simulator-bootstatus',timeout=60);simcalls.append(wait)
  if wait['exit_code']!=0 or wait['timeout']:raise RuntimeError('Simulator bootstatus failed')
  def run_case(version,case):
   record=build['results'][version];root=out/(version+'-'+(case or 'semantics'));root.mkdir();command=['xcrun','simctl','spawn',args.simulator,host,record['dylib'],root,frozen/'env-future.rb']
   if case:command += [frozen/'env-reentry.rb',case]
   result=inspect(call(command,root/'process'),case);result.update(version=version,case=case or 'semantics',library=record['dylib'],library_sha256=record['dylibSHA256']);records.append(result)
   print(('PASS' if result['pass'] else 'FAIL')+' '+version+' '+result['case']+' exit='+str(result['exit_code']),flush=True)
   if result['timeout']:raise RuntimeError('Timed-out spawned fixture: stop cohort and shutdown owned simulator, no gate waiver')
   return result['pass']
  semantic_results=[run_case(version,None) for version in args.variants]
  if args.reentry and all(semantic_results):
   for version in args.variants:
    for case in CASES:
     if not run_case(version,case):raise RuntimeError('Reentry case failed; stop, report root')
 except Exception as error:
  failure=str(error)
 else:failure=None
 finally:
  if booted:simcalls.append(call(['xcrun','simctl','shutdown',args.simulator],out/'simulator-shutdown'))
 after={p:{'before':v,'after':sha(Path(p)),'unchanged':v==sha(Path(p))} for p,v in inputs.items()}
 expected=len(args.variants)*(15 if args.reentry else 1)
 good=len(records)==expected and all(r['pass'] for r in records) and all(r['unchanged'] for r in after.values()) and not failure and all(c['exit_code']==0 and not c['timeout'] for c in simcalls)
 receipt={'status':'pass' if good else 'fail','scope':'pure MRI simulator ENV-specific host, never process ENV restoration','failure':failure,'requested_reentry':args.reentry,'core_build_receipt':str(buildpath),'core_build_receipt_sha256':sha(buildpath),'pins':pins,'inputs':after,'fixture_hashes':{p.name:sha(p) for p in frozen.iterdir()},'host_sha256':sha(host),'build':compilation,'simulator':args.simulator,'simulator_initial_state':device['state'],'simulator_calls':simcalls,'records':records,'limits':['No apps/games/user saves/device','New select snapshot contract, not legacy undefined enumeration equivalence','Not a 41-VM stability/performance cohort','Timeout shuts down only assigned owned simulator; does not waive resource gates']}
 (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print('Receipt '+str(out/'receipt.json'));return 0 if good else 1
if __name__=='__main__':raise SystemExit(main())
