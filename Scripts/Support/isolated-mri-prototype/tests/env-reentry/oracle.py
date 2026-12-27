#!/usr/bin/env python3
"""Observe existing local Mac MRI baselines in disposable processes only."""
import argparse,hashlib,json,os,re,shutil,subprocess,time
from pathlib import Path
HERE=Path(__file__).resolve().parent
ROOT=next(p for p in HERE.parents if (p/'project.yml').is_file())
CASES=['select-normal','select-clear','select-refill','select-nested','each-exception','each-break','each-refill','coerce-key','coerce-value','coerce-nested-get','gc-finalizer','bulk-invalid','legacy-return','bounded-stress']
def digest(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def main():
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('--output',type=Path,required=True);p.add_argument('--cases',nargs='+',choices=CASES,default=CASES);p.add_argument('--variants',nargs='+',choices=['ruby18','ruby19','ruby31'],default=['ruby18','ruby19','ruby31']);args=p.parse_args()
 out=args.output.resolve()
 if out.exists():p.error('Output already exists')
 out.mkdir(parents=True);frozen=out/'frozen';frozen.mkdir()
 for path in [HERE/'fixture.rb',Path(__file__).resolve()]:shutil.copy2(path,frozen/path.name)
 validator=ROOT/'output/implementacion-2026-10-02/ruby-validators/ruby'
 libraries={'ruby18':ROOT/'BuildArtifacts/MKXP/ruby18/mkxp-z.app/Contents/Frameworks/libruby.1.8.7.dylib','ruby19':ROOT/'BuildArtifacts/MKXP/ruby19/mkxp-z.app/Contents/Frameworks/libruby.1.9.1.dylib','ruby31':ROOT/'BuildArtifacts/MKXP/ruby30/mkxp-z.app/Contents/Frameworks/libruby.3.1.dylib'}
 records=[];inputs={str(validator):digest(validator)}
 for variant in args.variants:
  lib=libraries[variant]
  if not validator.is_file() or not lib.is_file():records.append({'variant':variant,'status':'unavailable'});continue
  inputs[str(lib)]=digest(lib)
  for case in args.cases:
   command=[str(validator)]+([] if variant=='ruby18' else ['--disable-gems'])+[str(frozen/'fixture.rb'),case]
   # No inherited host secrets. Ruby ENV.replace subsequently operates only
   # inside this disposable child. This never executes a session-core image.
   environment={'PATH':'/usr/bin:/bin','LANG':'C','LC_ALL':'C','RPGMR_RUBY_DYLIB':str(lib)}
   start=time.monotonic()
   try:
    proc=subprocess.run(command,env=environment,cwd=out,capture_output=True,timeout=8)
    code=proc.returncode;stdout=proc.stdout;stderr=proc.stderr;timed=False
   except subprocess.TimeoutExpired as e:
    code=None;stdout=e.stdout or b'';stderr=e.stderr or b'';timed=True
   prefix=out/(variant+'-'+case);prefix.with_suffix('.stdout.txt').write_bytes(stdout);prefix.with_suffix('.stderr.txt').write_bytes(stderr)
   text=stdout.decode('utf-8',errors='replace')
   record={'variant':variant,'ruby_version':re.findall(r'^MRI_VERSION (.+)$',text,re.M),'case':case,'command':command,'library_sha256':inputs[str(lib)],'exit_code':code,'timeout':timed,'seconds':round(time.monotonic()-start,3),'status':'completed' if code==0 and not timed and 'CASE_COMPLETE '+case in text else 'failed-or-crashed','observations':re.findall(r'^OBS (.+)$',text,re.M),'properties':dict(re.findall(r'^PROPERTY (\S+)=(true|false)$',text,re.M)),'coverage':re.findall(r'^COVERAGE (.+)$',text,re.M),'stdout':str(prefix.with_suffix('.stdout.txt')),'stderr':str(prefix.with_suffix('.stderr.txt'))}
   records.append(record);print(variant+' '+case+' '+record['status']+' exit='+str(code),flush=True)
 input_records={path:{'before_sha256':value,'after_sha256':digest(Path(path)),'unchanged':value==digest(Path(path))} for path,value in inputs.items()}
 receipt={'status':'oracle-observation-only','scope':'existing BuildArtifacts Mac interpreters, one disposable process per case; not new session MRI','fixtures':{x.name:digest(x) for x in frozen.iterdir()},'inputs':input_records,'records':records,'timeout_seconds':8,'limits':['Legacy mutating ENV.select raw-pointer behavior is not a safe semantic oracle','Property false is retained observation, not normalized to PASS','GC finalizer requires coverage=exercised; absence is not PASS','No runtime/harness edits, no new MRI/session image run, no games/app/device/sim']}
 (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');return 0 if all(r['unchanged'] for r in input_records.values()) else 1
if __name__=='__main__':raise SystemExit(main())
