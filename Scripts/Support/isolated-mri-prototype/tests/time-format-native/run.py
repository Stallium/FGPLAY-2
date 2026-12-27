#!/usr/bin/env python3
"""Frozen explicit-context formatter against Darwin strftime_l child oracle."""
import argparse,hashlib,json,os,shutil,subprocess,time
from pathlib import Path
HERE=Path(__file__).resolve().parent
LOCALES=['C','es_ES.UTF-8','ja_JP.UTF-8']
ZONES=['UTC0','GMT-3','EST5EDT,M3.2.0/2,M11.1.0/2']
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def main():
 ap=argparse.ArgumentParser();ap.add_argument('--source',type=Path,required=True);ap.add_argument('--formats',type=Path,required=True);ap.add_argument('--output',type=Path,required=True);a=ap.parse_args()
 source=a.source.resolve();out=a.output.resolve()
 if out.exists():ap.error('New output required')
 sealed=json.loads((source/'receipt.json').read_text())
 for n,h in sealed['inputs'].items():
  if sha(source/n)!=h:ap.error('Source seal mismatch '+n)
 out.mkdir(parents=True);frozen=out/'frozen';shutil.copytree(source,frozen)
 for p in [HERE/'driver.c',Path(__file__).resolve()]:shutil.copy2(p,frozen/p.name)
 shutil.copy2(a.formats,frozen/'formats.txt');(frozen/'mismatch-formats.txt').write_text('%z\n%s\n%Z\n')
 count=len((frozen/'formats.txt').read_text().splitlines());assert count==140
 calls=[];cases=[];failure=None;inspections=[]
 def call(args,tag,tz='UTC0',san=False):
  env={'PATH':'/usr/bin:/bin','LANG':'C','LC_ALL':'C','TZ':tz}
  if san:env.update(ASAN_OPTIONS='detect_leaks=0:abort_on_error=1',UBSAN_OPTIONS='halt_on_error=1:print_stacktrace=1')
  start=time.monotonic();p=subprocess.run([str(v) for v in args],capture_output=True,env=env,timeout=15)
  (out/(tag+'.stdout.txt')).write_bytes(p.stdout);(out/(tag+'.stderr.txt')).write_bytes(p.stderr)
  record={'command':[str(v) for v in args],'exit':p.returncode,'elapsed':time.monotonic()-start,'TZ':tz,'stdout':tag+'.stdout.txt','stderr':tag+'.stderr.txt'};calls.append(record);return p,record
 try:
  for mode,flags in [('plain',[]),('asan-ubsan',['-fsanitize=address,undefined','-fno-omit-frame-pointer'])]:
   objects=[]
   for name in ['session-time-zone.c','session-time-format.c']:
    obj=out/(mode+'-'+name+'.o');p,_=call(['xcrun','clang','-O1','-g','-Wall','-Wextra','-Werror','-fvisibility=hidden','-I',frozen,*flags,'-c',frozen/name,'-o',obj],mode+'-compile-'+name,san=bool(flags))
    if p.returncode:raise RuntimeError('Compile failed '+name)
    objects.append(obj)
   driver=out/(mode+'-driver');p,_=call(['xcrun','clang','-O1','-g','-Wall','-Wextra','-Werror','-I',frozen,*flags,frozen/'driver.c',*objects,'-o',driver],mode+'-link-driver',san=bool(flags))
   if p.returncode:raise RuntimeError('Driver link failed')
   p,_=call(['nm','-u',objects[1]],mode+'-formatter-imports')
   forbidden={'_tzset','_mktime','_strftime','_strftime_l','_localtime','_localtime_r','_getenv'}
   imports={line.split()[-1] for line in p.stdout.decode().splitlines() if line.strip()};good=p.returncode==0 and not imports&forbidden
   inspections.append({'mode':mode,'imports':sorted(imports),'forbiddenAbsent':good})
   if not good:raise RuntimeError('Formatter host TZ import')
   scenarios=[('same-'+str(i),z,z,frozen/'formats.txt') for i,z in enumerate(ZONES)]+[('different-0','UTC0','GMT-3',frozen/'mismatch-formats.txt'),('different-1','GMT-3',ZONES[2],frozen/'mismatch-formats.txt')]
   for li,locale in enumerate(LOCALES):
    for name,hosttz,private,formats in scenarios:
     stem=mode+'-'+str(li)+'-'+name
     oracle,ro=call([driver,'oracle',locale,private,formats],stem+'-oracle',private,bool(flags))
     if oracle.returncode:raise RuntimeError('Darwin oracle failed '+stem)
     candidate,rc=call([driver,'candidate',locale,private,formats],stem+'-candidate',hosttz,bool(flags))
     passed=candidate.returncode==0 and candidate.stdout==oracle.stdout and b'TIME_FORMAT_CHILD PASS' in candidate.stderr and b'runtime error:' not in candidate.stderr and b'AddressSanitizer' not in candidate.stderr
     difference=None
     if not passed:
      expected=oracle.stdout.decode(errors='replace').splitlines();actual=candidate.stdout.decode(errors='replace').splitlines()
      for j in range(max(len(expected),len(actual))):
       e=expected[j] if j<len(expected) else None;b=actual[j] if j<len(actual) else None
       if e!=b:difference={'row':j,'oracle':e,'candidate':b};break
     cases.append({'mode':mode,'locale':locale,'hostTZ':hosttz,'privateTZ':private,'kind':name,'rows':len(oracle.stdout.splitlines()),'pass':passed,'firstDifference':difference,'oracle':ro,'candidate':rc})
     if not passed:raise RuntimeError('First real failure '+stem)
 except Exception as e:failure=repr(e)
 preserved=all(sha(source/n)==h for n,h in sealed['inputs'].items())
 receipt={'status':'pass' if failure is None and len(cases)==30 and preserved else 'fail','failure':failure,'inputsUnchanged':preserved,'sourceReceipt':str(source/'receipt.json'),'frozenInputs':{str(p.relative_to(frozen)):sha(p) for p in frozen.rglob('*') if p.is_file()},'cases':cases,'calls':calls,'importChecks':inspections,'expectedCounts':{'sameTZCombinationsPerMode':140*3*3*3,'mismatchCombinationsPerMode':3*3*2,'tmZoneVariants':2,'modes':2,'totalRows':(140*3*3*3+3*3*2)*2*2},'limits':['Native Mac CLI children only; no MRI, app, simulator, device or game','Darwin strftime_l oracle uses its own child private TZ; inherited environment is fixture-only','Finite locales/dates/formats; no generic LC_TIME schema guarantee across OS versions','Buffers checked at 0,1,length+1,length and NULL/0; ASan/UBSan basic, no concurrent destroy','Host signatures check libc localtime/strftime before and after; no claim of all process state isolation','Oracle/candidate finite small buffers8192; no old IANA formatter executed']}
 (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print(json.dumps({'receipt':str(out/'receipt.json'),'status':receipt['status'],'failure':failure,'cases':len(cases)}));return receipt['status']!='pass'
if __name__=='__main__':raise SystemExit(main())
