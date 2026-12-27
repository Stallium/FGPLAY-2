#!/usr/bin/env python3
"""Native Mac child tests of actual explicit-TZ component; first failure stops."""
import argparse,hashlib,json,shutil,subprocess,os
from pathlib import Path
HERE=Path(__file__).resolve().parent;ROOT=HERE.parent.parent
CASES=['contexts','host-state','name-lifetime','utc-minus-one','invalid-recovery','same-context-workers','different-context-workers','cleanup']
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def main():
 ap=argparse.ArgumentParser();ap.add_argument('--output',type=Path,required=True);a=ap.parse_args()
 if a.output.exists():ap.error('Unique evidence directory required')
 out=a.output.resolve();out.mkdir(parents=True);frozen=out/'frozen';frozen.mkdir();paths=[ROOT/'session-time-zone.c',ROOT/'session-time-zone.h',HERE/'probe.c',HERE/'driver.c',Path(__file__).resolve()]+list((ROOT/'vendor/tzcode2026e').glob('*'))
 expected={'session-time-zone.c':'adf311643bc711796e7fa0ece668b21572ae46cedc966776682e8b208b9cb7db','session-time-zone.h':'5d1ffa7fba7de68ad1877be2887c5430d6d91af3c02168a289b8617b6b4f0801'}
 before={str(p):sha(p) for p in paths if p.is_file()}
 for name,digest in expected.items():
  if sha(ROOT/name)!=digest:ap.error('Coordinated component SHA changed: '+name)
 for p in paths:
  if not p.is_file():continue
  target=frozen/('vendor/tzcode2026e/'+p.name if p.parent.name=='tzcode2026e' else p.name);target.parent.mkdir(exist_ok=True,parents=True);shutil.copy2(p,target)
 calls=[];cases=[];failure=None;link=[]
 def call(args,tag,env=None):
  p=subprocess.run([str(x) for x in args],capture_output=True,timeout=15,env=env or {'PATH':'/usr/bin:/bin','LANG':'C','LC_ALL':'C','TZ':'UTC0'})
  (out/(tag+'.stdout.txt')).write_bytes(p.stdout);(out/(tag+'.stderr.txt')).write_bytes(p.stderr);r={'command':[str(x) for x in args],'exit':p.returncode,'stdout':tag+'.stdout.txt','stderr':tag+'.stderr.txt'};calls.append(r);return p,r
 try:
  for mode,flags in [('plain',[]),('asan-ubsan',['-fsanitize=address,undefined','-fno-omit-frame-pointer'])]:
   objs=[]
   for name in ['session-time-zone.c','probe.c']:
    obj=out/(mode+'-'+name+'.o');p,_=call(['xcrun','clang','-O1','-g','-Wall','-Wextra','-Werror','-fvisibility=hidden','-I',frozen,*flags,'-c',frozen/name,'-o',obj],mode+'-compile-'+name)
    if p.returncode:raise RuntimeError('Compilation failed '+name)
    objs.append(obj)
   module=out/(mode+'.dylib');driver=out/(mode+'-driver')
   p,_=call(['xcrun','clang','-dynamiclib',*flags,*objs,'-o',module],mode+'-link')
   if p.returncode:raise RuntimeError('Module link failed')
   p,_=call(['xcrun','clang','-O1','-g','-Wall','-Wextra','-Werror',*flags,frozen/'driver.c','-o',driver],mode+'-driver-build')
   if p.returncode:raise RuntimeError('Driver build failed')
   for command,tag in [(['nm','-m',module],'symbols'),(['nm','-u',module],'imports'),(['xcrun','dyld_info','-exports',module],'exports'),(['otool','-L',module],'dependencies')]:
    p,_=call(command,mode+'-'+tag)
    if p.returncode:raise RuntimeError('Inspection failed '+tag)
    if tag=='exports':
     names=[line.split()[-1] for line in p.stdout.decode().splitlines() if line.strip().startswith('0x')];allowed={'_probe_run'}
     if mode!='plain':allowed|={'___asan_init','___asan_version_mismatch_check_apple_clang_1700'} # Actual ASan dylib exports still expected probe only.
     good=all(n in allowed for n in names) and '_probe_run' in names;link.append({'mode':mode,'exports':names,'allowedOnly':good})
     if not good:raise RuntimeError('Unexpected dylib exports')
   for name in CASES:
    env={'PATH':'/usr/bin:/bin','LANG':'C','LC_ALL':'C','TZ':'UTC0','ASAN_OPTIONS':'abort_on_error=1:detect_leaks=0','UBSAN_OPTIONS':'halt_on_error=1:print_stacktrace=1'}
    p,r=call([driver,module,name],mode+'-'+name,env);passed=p.returncode==0 and ('TIME_ZONE_CASE '+name+' PASS') in p.stdout.decode() and b'ERROR: AddressSanitizer' not in p.stderr and b'runtime error:' not in p.stderr;cases.append({'mode':mode,'case':name,'pass':passed,'call':r})
    if not passed:raise RuntimeError('First real failure '+mode+'/'+name)
 except Exception as e:failure=repr(e)
 after={p:sha(Path(p)) for p in before};receipt={'status':'pass' if failure is None and len(cases)==16 and before==after else 'fail','failure':failure,'cases':cases,'calls':calls,'linkChecks':link,'inputs':{p:{'before':v,'after':after[p],'unchanged':v==after[p]} for p,v in before.items()},'frozen':{str(p.relative_to(frozen)):sha(p) for p in frozen.rglob('*') if p.is_file()},'limits':['Explicit context native component only, no libc wrappers/ENV integration or MRI/app/simulator/device','Destroy is tested after all workers join, not concurrent destruction','Mac ASan/UBSan only; LeakSanitizer unavailable/disabled; FD baseline scanned0..511','Finite workloads and interned tm_zone lifetime only until context destroy','Only probe_run is public in test dylib; actual component and prefixed IANA symbols hidden']}
 (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print(out/'receipt.json');print(receipt['status'],failure);return receipt['status']!='pass'
if __name__=='__main__':raise SystemExit(main())
