#!/usr/bin/env python3
"""Explicit-locale real module, independent caller TU, two private images; Mac children only."""
import argparse,hashlib,json,os,platform,shutil,subprocess
from pathlib import Path
HERE=Path(__file__).resolve().parent;ROOT=HERE.parent.parent
EXPECTED={'session-locale.c':'a15fd035d1c919bf6da91836250cca1710d9d20d7aa55e55c38bc9f29e18b273','session-locale.h':'3a58f959d13e97a60237ebef05f36c43116774a0a385d6328749e26d36484fbe'}
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def main():
 ap=argparse.ArgumentParser();ap.add_argument('--output',type=Path,required=True);a=ap.parse_args()
 if a.output.exists():ap.error('New output required')
 out=a.output.resolve();out.mkdir(parents=True);frozen=out/'frozen';frozen.mkdir();paths=[ROOT/n for n in EXPECTED]+[HERE/n for n in ['caller.c','wrapper.c','driver.c','run.py']]
 for n,s in EXPECTED.items():
  if sha(ROOT/n)!=s:ap.error('Coordinated source hash changed '+n)
 before={str(p):sha(p) for p in paths}
 for p in paths:shutil.copy2(p,frozen/p.name)
 calls=[];cases=[];objects=[];links=[];failure=None;available=[];chosen=None
 def call(args,tag,env=None):
  p=subprocess.run([str(x) for x in args],capture_output=True,timeout=15,env=env or {'PATH':'/usr/bin:/bin','LANG':'C','LC_ALL':'C'})
  (out/(tag+'.stdout.txt')).write_bytes(p.stdout);(out/(tag+'.stderr.txt')).write_bytes(p.stderr);r={'command':[str(x) for x in args],'exit':p.returncode,'stdout':tag+'.stdout.txt','stderr':tag+'.stderr.txt'};calls.append(r);return p,r
 try:
  p,_=call(['locale','-a'],'available-locales');available=p.stdout.decode().splitlines()
  chosen=next((n for n in ['es_ES.UTF-8','es_ES.utf8','en_US.UTF-8','UTF-8'] if n in available),None)
  if not chosen:raise RuntimeError('No requested UTF8 locale available')
  for sdk,target in [('macosx',platform.machine()+'-apple-macos13.0'),('iphonesimulator','arm64-apple-ios18.0-simulator'),('iphoneos','arm64-apple-ios18.0')]:
   for name in ['session-locale.c','caller.c','wrapper.c']:
    obj=out/(sdk+'-'+name+'.o');p,r=call(['xcrun','--sdk',sdk,'clang','-target',target,'-O1','-g','-Wall','-Wextra','-Werror','-fvisibility=hidden','-I',frozen,'-c',frozen/name,'-o',obj],sdk+'-compile-'+name)
    if p.returncode:raise RuntimeError('Platform compile failed '+sdk+'/'+name)
    objects.append({'platform':sdk,'source':name,'object':str(obj),'sha256':sha(obj),'executed':False})
  for mode,flags in [('plain',[]),('asan-ubsan',['-fsanitize=address,undefined','-fno-omit-frame-pointer'])]:
   objs=[]
   for name in ['session-locale.c','caller.c','wrapper.c']:
    obj=out/(mode+'-'+name+'.o');p,_=call(['xcrun','clang','-O1','-g','-Wall','-Wextra','-Werror','-fvisibility=hidden','-I',frozen,*flags,'-c',frozen/name,'-o',obj],mode+'-compile-'+name)
    if p.returncode:raise RuntimeError('Native compile failed '+name)
    objs.append(obj)
   modules=[]
   for suffix in ['A','B']:
    lib=out/(mode+'-'+suffix+'.dylib');p,_=call(['xcrun','clang','-dynamiclib',*flags,*objs,'-install_name',lib,'-o',lib],mode+'-'+suffix+'-link')
    if p.returncode:raise RuntimeError('Link failed')
    modules.append(lib)
    p,_=call(['xcrun','dyld_info','-exports',lib],mode+'-'+suffix+'-exports');exports=[l.split()[-1] for l in p.stdout.decode().splitlines() if l.strip().startswith('0x')]
    good=p.returncode==0 and set(exports)=={'_test_initialize','_test_destroy','_test_information'};links.append({'mode':mode,'image':suffix,'exports':exports,'allowedOnly':good})
    if not good:raise RuntimeError('Unexpected exports')
    p,_=call(['nm','-u',lib],mode+'-'+suffix+'-imports')
    if p.returncode or '_nl_langinfo\n' in p.stdout.decode():raise RuntimeError('Caller nl_langinfo remained host import')
   p,_=call(['nm','-u',out/(mode+'-caller.c.o')],mode+'-caller-imports');assert '_nl_langinfo' in p.stdout.decode()
   p,_=call(['nm','-m',modules[0]],mode+'-symbols');assert '_nl_langinfo' in p.stdout.decode()
   driver=out/(mode+'-driver');p,_=call(['xcrun','clang','-O1','-g','-Wall','-Wextra','-Werror',*flags,frozen/'driver.c','-o',driver],mode+'-driver-build')
   if p.returncode:raise RuntimeError('Driver build failed')
   for name in ['isolation','lifecycle']:
    env={'PATH':'/usr/bin:/bin','LANG':'C','LC_ALL':'C','ASAN_OPTIONS':'abort_on_error=1:detect_leaks=0','UBSAN_OPTIONS':'halt_on_error=1:print_stacktrace=1'}
    p,r=call([driver,*modules,name,chosen],mode+'-'+name,env);good=p.returncode==0 and ('LOCALE_CASE '+name+' PASS') in p.stdout.decode() and b'ERROR: AddressSanitizer' not in p.stderr and b'runtime error:' not in p.stderr;cases.append({'mode':mode,'case':name,'pass':good,'call':r})
    if not good:raise RuntimeError('First real failure '+mode+'/'+name)
 except Exception as e:failure=repr(e)
 after={p:sha(Path(p)) for p in before};receipt={'status':'pass' if not failure and len(cases)==4 and before==after else 'fail','failure':failure,'selectedUTF8Locale':chosen,'availableLocales':available,'cases':cases,'platformObjects':objects,'linkChecks':links,'calls':calls,'inputs':{p:{'before':v,'after':after[p],'unchanged':v==after[p]} for p,v in before.items()},'frozen':{p.name:sha(p) for p in frozen.iterdir()},'limits':['Mac native children only; 3platform objects compile-only, no MRI/app/simulator/device','Actual hidden nl_langinfo called from separately compiled ordinary caller TU','Destroy after join; reinit after destroy rejects EALREADY per immutable-image contract','ASan/UBSan workload only, no TSan/LeakSanitizer or complete libc locale interposition']}
 (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print(out/'receipt.json');print(receipt['status'],failure);return receipt['status']!='pass'
if __name__=='__main__':raise SystemExit(main())
