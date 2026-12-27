#!/usr/bin/env python3
"""MRI19 encoding A/B technical cohort; no app/game/device activity."""
import argparse,json,re,shutil,subprocess,platform
from pathlib import Path
from run import call,inspect,sha,SIMULATOR
HERE=Path(__file__).resolve().parent
def main():
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('--build-receipt',required=True,type=Path);p.add_argument('--output',required=True,type=Path);args=p.parse_args()
 out=args.output.resolve()
 if out.exists():p.error('Output already exists')
 buildpath=args.build_receipt.resolve();build=json.loads(buildpath.read_text());record=build.get('results',{}).get('19')
 if build.get('status')!='built' or build.get('platform')!='iphonesimulator' or not record:p.error('Built MRI19 simulator receipt required')
 out.mkdir(parents=True);frozen=out/'frozen';frozen.mkdir();inputs={str(buildpath):sha(buildpath)}
 sources=[HERE/'encoding-fixture-host.c',HERE.parent/'mri-fixture-host.c',HERE.parent/'environment-fixture-host.c',HERE/'env-future.rb',HERE/'encoding-capabilities.rb',HERE/'run.py',Path(__file__).resolve()]
 for source in sources:shutil.copy2(source,frozen/source.name);inputs[str(source)]=sha(source)
 shutil.copy2(buildpath,frozen/'core-build-receipt.json');pins=[]
 for name,expected in build['inputSHA256'].items():
  source=buildpath.parent/'inputs'/name;inputs[str(source)]=sha(source);pins.append({'path':str(source),'expected':expected,'actual':sha(source),'pass':sha(source)==expected})
 lib=Path(record['dylib']);inputs[str(lib)]=sha(lib);pins.append({'path':str(lib),'expected':record['dylibSHA256'],'actual':sha(lib),'pass':sha(lib)==record['dylibSHA256']})
 if not all(x['pass'] for x in pins):p.error('Pin mismatch')
 host=out/'encoding-fixture-host'
 compilation=call(['xcrun','--sdk','iphonesimulator','clang','-target',platform.machine()+'-apple-ios18.0-simulator','-O0','-g','-Wall','-Wextra',frozen/'encoding-fixture-host.c','-o',host],out/'host-build')
 if compilation['exit_code']!=0 or compilation['timeout']:
  (out/'receipt.json').write_text(json.dumps({'status':'compile-failed','build':compilation},indent=2)+'\n');return 1
 inventory=json.loads(subprocess.check_output(['xcrun','simctl','list','devices','-j']));device=next(x for a in inventory['devices'].values() for x in a if x['udid']==SIMULATOR)
 if device['state']!='Shutdown':p.error('Simulator owned by another current user; expected Shutdown')
 simcalls=[];booted=False;result=None;failure=None
 try:
  boot=call(['xcrun','simctl','boot',SIMULATOR],out/'simulator-boot');simcalls.append(boot);booted=boot['exit_code']==0
  if not booted:raise RuntimeError('Boot failed')
  wait=call(['xcrun','simctl','bootstatus',SIMULATOR,'-b'],out/'simulator-bootstatus',timeout=60);simcalls.append(wait)
  if wait['exit_code']!=0 or wait['timeout']:raise RuntimeError('Bootstatus failed')
  result=inspect(call(['xcrun','simctl','spawn',SIMULATOR,host,lib,out,frozen/'env-future.rb',frozen/'encoding-capabilities.rb','capabilities'],out/'process'),None)
  text=Path(result['stdout']).read_text(errors='replace');checks=re.findall(r'^ENC_CHECK (\S+) (PASS|FAIL)$',text,re.M)
  result['encoding_checks']=checks;result['encoding_error_classes']=re.findall(r'^ENC_ERROR (.+)$',text,re.M);result['encoding_owners_pass']=re.findall(r'^ENC_CAPABILITIES_PASS owner=(\S+) .+$',text,re.M)
  result['requires']=re.findall(r'^ENC_REQUIRE feature=(\S+) first=(\S+)$',text,re.M);result['initial_defaults']=re.findall(r'^ENC_INITIAL_DEFAULTS owner=(\S+) tuple=(.+)$',text,re.M)
  good=result['pass'] and result['encoding_owners_pass']==['A','B'] and len(checks)>=296 and all(v=='PASS' for _,v in checks)
  good=good and len(result['requires'])==18 and all(v=='false' for _,v in result['requires']) and 'ENC_HOST_DEFAULTS_COPIED=1 ' in text
  expected={'encoding-loaded-A','encoding-A','encoding-loaded-B','encoding-B'};good=good and expected<={s for s,_ in result['evals']}
  good=good and len(result['initial_defaults'])==2 and result['initial_defaults'][0][1]==result['initial_defaults'][1][1]
  result['pass']=bool(good)
 except Exception as error:failure=str(error)
 finally:
  if booted:simcalls.append(call(['xcrun','simctl','shutdown',SIMULATOR],out/'simulator-shutdown'))
 after={path:{'before':value,'after':sha(Path(path)),'unchanged':value==sha(Path(path))} for path,value in inputs.items()}
 good=result and result['pass'] and not failure and all(x['unchanged'] for x in after.values()) and all(x['exit_code']==0 and not x['timeout'] for x in simcalls)
 receipt={'status':'pass' if good else 'fail','scope':'pure MRI19 encoding A/B with explicit snapshot ENV and caller-owned default metadata; not app/EngineHost','failure':failure,'core_build_receipt_sha256':sha(buildpath),'pins':pins,'inputs':after,'frozen':{x.name:sha(x) for x in frozen.iterdir()},'build':compilation,'host_sha256':sha(host),'simulator':SIMULATOR,'simulator_calls':simcalls,'result':result,'limits':['No guard-liveness allocation counter proof','Two VMs only, not memory longevity cohort','Not a cold source build or physical performance test','Host baseline snapshot captured without concurrent writers, joins preserve scope','No app/game/device/saves']}
 (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print(('PASS' if good else 'FAIL')+' MRI19 encoding A/B; receipt '+str(out/'receipt.json'));return 0 if good else 1
if __name__=='__main__':raise SystemExit(main())
