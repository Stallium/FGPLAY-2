#!/usr/bin/env python3
"""Read-only symbol verifier on six real TIME artifacts plus pre-TIME negative."""
import argparse,hashlib,json,shutil,subprocess,sys,time
from pathlib import Path
HERE=Path(__file__).resolve().parent;ROOT=HERE.parent.parent
BUILDS={'v31sim':('/tmp/rpgmr-isolated-mri-v31-private-time-sim-20261003/receipt.json','bba9d9c9e463a5b48d234d02d4ca821bda4afd7bd3058bbf0420055748e606cd'),'v32device':('/tmp/rpgmr-isolated-mri-v32-private-time-device-20261003/receipt.json','956302a956da504f5d3308326682b29b6326b5b7d6d9de106ceea109803471dc'),'v29negative':('/tmp/rpgmr-isolated-mri-v29-private-io-sim-20261003/receipt.json','4a8585c5490aed1f1fb87090d62e6205544f8ba21cf8eea4ab3d96ce8e3676b5')}
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def main():
 ap=argparse.ArgumentParser();ap.add_argument('--output',type=Path,required=True);a=ap.parse_args();out=a.output.resolve()
 if out.exists():ap.error('New output required')
 originals={};parsed={}
 for name,(path,digest) in BUILDS.items():
  p=Path(path)
  if sha(p)!=digest:ap.error('Build receipt mismatch '+name)
  d=json.loads(p.read_text())
  if d['status']!='built' or not d['originalsHashUnchanged']:ap.error('Not a completed preserved build '+name)
  versions=['18'] if name=='v29negative' else ['18','19','31']
  for v in versions:
   binary=Path(d['results'][v]['dylib']);h=sha(binary)
   if h!=d['results'][v]['dylibSHA256']:ap.error('Native artifact mismatch '+name+'/'+v)
   originals[str(binary)]=h
  originals[str(p)]=digest;parsed[name]=d
 out.mkdir(parents=True);frozen=out/'frozen';frozen.mkdir();source=ROOT/'verify-time-link.py';originals[str(source.resolve())]=sha(source)
 shutil.copy2(source,frozen/source.name);shutil.copy2(Path(__file__),frozen/'run.py')
 for name,(path,_) in BUILDS.items():shutil.copy2(path,frozen/(name+'-build-receipt.json'))
 cases=[];failure=None
 try:
  for name,d in parsed.items():
   for v in (['18'] if name=='v29negative' else ['18','19','31']):
    binary=Path(d['results'][v]['dylib']);receipt=out/(name+'-'+v+'-time-link.json');command=[sys.executable,str(frozen/source.name),str(binary),'--receipt',str(receipt)]
    start=time.monotonic();p=subprocess.run(command,capture_output=True,env={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin','LANG':'C','LC_ALL':'C','PYTHONDONTWRITEBYTECODE':'1'},timeout=15)
    stem=name+'-'+v;(out/(stem+'.stdout.txt')).write_bytes(p.stdout);(out/(stem+'.stderr.txt')).write_bytes(p.stderr)
    result=json.loads(receipt.read_text());negative=name=='v29negative';good=(p.returncode==1 and not result['pass'] and bool(result['forbiddenImports'])) if negative else p.returncode==0 and result['pass']
    cases.append({'build':name,'version':v,'expectedNegative':negative,'command':command,'exitCode':p.returncode,'elapsed':time.monotonic()-start,'pass':good,'receipt':receipt.name,'receiptSHA256':sha(receipt),'binarySHA256':sha(binary),'forbiddenImports':result['forbiddenImports'],'stdout':stem+'.stdout.txt','stderr':stem+'.stderr.txt'})
    if not good:raise RuntimeError('First unexpected result '+stem)
 except Exception as e:failure=repr(e)
 after={p:sha(Path(p)) for p in originals};unchanged=all(after[p]==h for p,h in originals.items());result={'status':'pass' if not failure and len(cases)==7 and unchanged else 'fail','failure':failure,'cases':cases,'inputs':{p:{'before':h,'after':after[p],'unchanged':h==after[p]} for p,h in originals.items()},'frozenInputs':{p.name:sha(p) for p in frozen.iterdir()},'limits':['Only dyld_info/nm plus artifact SHA, libraries never loaded; no compiler/build/VM/app/simulator/device','This validates named image-local TIME/locale symbols and lifecycle exports only, not caller/runtime integration','Existing full15/18 build gates are not rerun; pre-TIME v29 is a real negative by host-time imports']}
 (out/'receipt.json').write_text(json.dumps(result,indent=2)+'\n');print(json.dumps({'status':result['status'],'failure':failure,'cases':len(cases),'receipt':str(out/'receipt.json')}));return result['status']!='pass'
if __name__=='__main__':raise SystemExit(main())
