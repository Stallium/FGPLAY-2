#!/usr/bin/env python3
"""Bounded actual hidden asctime/ctime boundary; independent caller DSO."""
import argparse,hashlib,json,platform,shutil,subprocess,time
from pathlib import Path
HERE=Path(__file__).resolve().parent
SOURCES=['session-environment.c','session-locale.c','session-time-zone.c','session-time-format.c','session-time-interpose.c','caller.c','wrapper.c']
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def main():
 ap=argparse.ArgumentParser();ap.add_argument('--source',type=Path,required=True);ap.add_argument('--output',type=Path,required=True);a=ap.parse_args();source=a.source.resolve();out=a.output.resolve()
 if out.exists():ap.error('New output required')
 seal=json.loads((source/'receipt.json').read_text())
 for n,h in seal['inputs'].items():
  if sha(source/n)!=h:ap.error('Source seal mismatch '+n)
 out.mkdir(parents=True);frozen=out/'frozen';shutil.copytree(source,frozen)
 for n in ['run.py','caller.c','wrapper.c','driver.c']:shutil.copy2(HERE/n,frozen/n)
 calls=[];cases=[];objects=[];links=[];failure=None
 def call(args,tag,san=False):
  env={'PATH':'/usr/bin:/bin','LANG':'C','LC_ALL':'C','TZ':'UTC0'}
  if san:env.update(ASAN_OPTIONS='detect_leaks=0:abort_on_error=1',UBSAN_OPTIONS='halt_on_error=1:print_stacktrace=1')
  start=time.monotonic();p=subprocess.run([str(v) for v in args],capture_output=True,env=env,timeout=15)
  (out/(tag+'.stdout.txt')).write_bytes(p.stdout);(out/(tag+'.stderr.txt')).write_bytes(p.stderr)
  r={'command':[str(v) for v in args],'exit':p.returncode,'elapsed':time.monotonic()-start,'stdout':tag+'.stdout.txt','stderr':tag+'.stderr.txt'};calls.append(r);return p,r
 try:
  for mode,flags in [('plain',[]),('asan-ubsan',['-fsanitize=address,undefined','-fno-omit-frame-pointer'])]:
   compiled=[]
   for name in SOURCES:
    obj=out/(mode+'-'+name+'.o');p,_=call(['xcrun','clang','-O1','-g','-Wall','-Wextra','-Werror','-fvisibility=hidden','-I',frozen,*flags,'-c',frozen/name,'-o',obj],mode+'-compile-'+name,bool(flags))
    if p.returncode:raise RuntimeError('Compile failed '+name)
    compiled.append(obj)
   image=out/(mode+'.dylib');p,_=call(['xcrun','clang','-dynamiclib',*flags,*compiled,'-install_name',image,'-o',image],mode+'-link-module',bool(flags))
   if p.returncode:raise RuntimeError('DSO link failed')
   p,_=call(['nm','-u',out/(mode+'-caller.c.o')],mode+'-caller-imports');caller={line.split()[-1] for line in p.stdout.decode().splitlines() if line.strip()};expected={'_asctime','_asctime_r','_ctime','_ctime_r','_localtime'}
   if p.returncode or not expected<=caller:raise RuntimeError('Independent ordinary caller symbols missing')
   p,_=call(['nm','-u',image],mode+'-module-imports');imports={line.split()[-1] for line in p.stdout.decode().splitlines() if line.strip()}
   if p.returncode or expected&imports:raise RuntimeError('Time callers remain host imports')
   p,_=call(['xcrun','dyld_info','-exports',image],mode+'-module-exports');exports={line.split()[-1] for line in p.stdout.decode().splitlines() if line.strip().startswith('0x')}
   if p.returncode or expected&exports:raise RuntimeError('Libc wrappers exported globally')
   links.append({'mode':mode,'callerImports':sorted(caller),'moduleImports':sorted(imports),'moduleExports':sorted(exports),'callerBoundImageLocally':True})
   driver=out/(mode+'-driver');p,_=call(['xcrun','clang','-O1','-g','-Wall','-Wextra','-Werror',*flags,frozen/'driver.c','-o',driver],mode+'-driver-build',bool(flags))
   if p.returncode:raise RuntimeError('Driver build failed')
   for name,locale in [('ascii','C'),('ctime','C'),('tls','C'),('ctime','es_ES.UTF-8')]:
    tag=mode+'-'+name+'-'+locale;p,r=call([driver,image,name,locale],tag,bool(flags));good=p.returncode==0 and ('ASCTIME_CASE '+name+' PASS') in p.stdout.decode() and b'AddressSanitizer' not in p.stderr and b'runtime error:' not in p.stderr;cases.append({'mode':mode,'case':name,'locale':locale,'pass':good,'call':r})
    if not good:raise RuntimeError('First real failure '+tag)
  for sdk,target in [('macosx',platform.machine()+'-apple-macos13.0'),('iphoneos','arm64-apple-ios18.0'),('iphonesimulator','arm64-apple-ios18.0-simulator')]:
   for name in ['session-time-interpose.c','caller.c']:
    obj=out/(sdk+'-'+name+'.o');p,_=call(['xcrun','--sdk',sdk,'clang','-target',target,'-O1','-Wall','-Wextra','-Werror','-fvisibility=hidden','-I',frozen,'-c',frozen/name,'-o',obj],sdk+'-compile-'+name)
    if p.returncode:raise RuntimeError('Platform object failed '+sdk+'/'+name)
    objects.append({'platform':sdk,'source':name,'sha256':sha(obj),'executed':False})
 except Exception as e:failure=repr(e)
 unchanged=all(sha(source/n)==h for n,h in seal['inputs'].items())
 r={'status':'pass' if not failure and len(cases)==8 and len(objects)==6 and unchanged else 'fail','failure':failure,'cases':cases,'calls':calls,'platformObjects':objects,'linkChecks':links,'sourceReceipt':str(source/'receipt.json'),'frozenInputs':{str(p.relative_to(frozen)):sha(p) for p in frozen.rglob('*') if p.is_file()},'inputsUnchanged':unchanged,'limits':['Native macOS CLI children only; platform objects compile-only, no MRI/app/simulator/device','ENV empty private snapshot, time defaultGMT-2/C; extra ctime es_ES UTF8 for English names','24 finite ASCII cases versus host libc; 26-byte output and outside guards, failureEOVERFLOW leaves output intact','ctime expected from public Darwin gmtime(epoch+7200)+asctime; host UTC0 signature unchanged','Three threads synchronized by mutex/condition, distinct internal ascii and calendar pointers and bytes; no concurrent destruction','No lifecycle matrix repeated, destroy occurs after callers join; NOLOAD check only this DSO','ASan/UBSan basic only, no TSan/LeakSanitizer or general libc sandbox guarantee']}
 (out/'receipt.json').write_text(json.dumps(r,indent=2)+'\n');print(json.dumps({'receipt':str(out/'receipt.json'),'status':r['status'],'failure':failure,'cases':len(cases)}));return r['status']!='pass'
if __name__=='__main__':raise SystemExit(main())
