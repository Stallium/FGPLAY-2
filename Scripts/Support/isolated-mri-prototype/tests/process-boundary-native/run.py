#!/usr/bin/env python3
"""Embedded-process rejects only; no real fork/exec baseline or syscalls."""
import argparse,hashlib,json,platform,shutil,subprocess,time
from pathlib import Path
HERE=Path(__file__).resolve().parent
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def main():
 ap=argparse.ArgumentParser();ap.add_argument('--source',type=Path,required=True);ap.add_argument('--output',type=Path,required=True);a=ap.parse_args();source=a.source.resolve();out=a.output.resolve()
 if out.exists():ap.error('New output required')
 seal=json.loads((source/'receipt.json').read_text())
 for n,h in seal['inputs'].items():
  if sha(source/n)!=h:ap.error('Source seal mismatch '+n)
 out.mkdir(parents=True);frozen=out/'frozen';shutil.copytree(source,frozen)
 for n in ['caller.c','host.c','run.py']:shutil.copy2(HERE/n,frozen/n)
 cases=[];calls=[];verifiers=[];objects=[];failure=None
 def call(args,tag,san=False):
  env={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin','LANG':'C','LC_ALL':'C','PYTHONDONTWRITEBYTECODE':'1'}
  if san:env.update(ASAN_OPTIONS='detect_leaks=0:halt_on_error=1',UBSAN_OPTIONS='halt_on_error=1:print_stacktrace=1')
  start=time.monotonic();p=subprocess.run([str(v) for v in args],stdin=subprocess.DEVNULL,capture_output=True,env=env,timeout=15)
  (out/(tag+'.stdout.txt')).write_bytes(p.stdout);(out/(tag+'.stderr.txt')).write_bytes(p.stderr);r={'command':[str(v) for v in args],'exitCode':p.returncode,'elapsed':time.monotonic()-start,'stdout':tag+'.stdout.txt','stderr':tag+'.stderr.txt'};calls.append(r);return p,r
 try:
  for mode,flags in [('plain',[]),('asan-ubsan',['-fsanitize=address,undefined','-fno-omit-frame-pointer'])]:
   common=['xcrun','clang','-std=gnu11','-O1','-g','-Wall','-Wextra','-Werror'];caller=out/(mode+'-caller.o');adapter=out/(mode+'-adapter.o');image=out/(mode+'.dylib');host=out/(mode+'-host')
   for name,target in [('caller.c',caller),('session-stdio-interpose.c',adapter)]:
    p,_=call(common+flags+['-fvisibility=hidden','-I',frozen,'-c',frozen/name,'-o',target],mode+'-compile-'+name,bool(flags))
    if p.returncode:raise RuntimeError('Compile failed '+name)
   p,_=call(common+flags+['-dynamiclib',adapter,caller,'-install_name',image,'-o',image],mode+'-image-link',bool(flags))
   if p.returncode:raise RuntimeError('Image link failed')
   verification=out/(mode+'-stdio-link.json');p,r=call(['python3',frozen/'verify-stdio-link.py',image,'--receipt',verification],mode+'-stdio-link',bool(flags));data=json.loads(verification.read_text());verifiers.append({'mode':mode,'receipt':verification.name,'SHA256':sha(verification),'coveredNames':len(data['checks']),'pass':data['pass'],'call':r})
   if p.returncode or not data['pass']:raise RuntimeError('Rejecting DSO symbols must be local BEFORE calls')
   p,r=call(['nm','-u',caller],mode+'-caller-imports');expected={'_fork','_execl','_execle','_execv','_execve','_popen','_popen$DARWIN_EXTSN','_pclose'};symbols={line.split()[-1] for line in p.stdout.decode().splitlines() if line.strip()}
   if p.returncode or not expected<=symbols:raise RuntimeError('Caller imports do not cover expected process ABIs')
   p,_=call(common+flags+[frozen/'host.c','-o',host],mode+'-host-build',bool(flags))
   if p.returncode:raise RuntimeError('Host build failed')
   private=out/(mode+'-child');private.mkdir();p,r=call([host,image,private],mode+'-process-rejects',bool(flags));good=p.returncode==0 and b'PROCESS_BOUNDARY PASS calls=9' in p.stdout and b'AddressSanitizer' not in p.stderr and b'runtime error:' not in p.stderr and not(private/'shell-marker').exists();cases.append({'mode':mode,'pass':good,'call':r,'callerImports':sorted(symbols),'markerAbsent':not(private/'shell-marker').exists()})
   if not good:raise RuntimeError('First real failure '+mode)
  for sdk,target in [('macosx',platform.machine()+'-apple-macos14.0'),('iphoneos','arm64-apple-ios18.0'),('iphonesimulator','arm64-apple-ios18.0-simulator')]:
   for name in ['session-stdio-interpose.c','session-stdio.c']:
    obj=out/(sdk+'-'+name+'.o');p,_=call(['xcrun','--sdk',sdk,'clang','-target',target,'-std=gnu11','-O2','-Wall','-Wextra','-Werror','-fvisibility=hidden','-I',frozen,'-c',frozen/name,'-o',obj],sdk+'-compile-'+name)
    if p.returncode:raise RuntimeError('Platform object failed '+sdk+'/'+name)
    objects.append({'platform':sdk,'source':name,'SHA256':sha(obj),'executed':False})
 except Exception as e:failure=repr(e)
 preserved=all(sha(source/n)==h for n,h in seal['inputs'].items());r={'status':'pass' if not failure and len(cases)==2 and len(objects)==6 and preserved else 'fail','failure':failure,'cases':cases,'verifiers':verifiers,'platformObjects':objects,'calls':calls,'sourceReceipt':str(source/'receipt.json'),'frozenInputs':{str(p.relative_to(frozen)):sha(p) for p in frozen.rglob('*') if p.is_file()},'inputsUnchanged':preserved,'limits':['Only current candidate hidden process API rejects; no real fork/exec/popen baseline, no numeric syscall repetition','Caller ordinary TU and explicit popen Darwin symbol; verifier must pass before running any process call','Owned macOS child only with nonexistent executable and shell marker that must stay absent','Child absence observed through ECHILD after each call; STDIO and owned target FD inode/flags/offset/NOSIGPIPE/bytes preserved; dispositions all queryable signals unchanged','Descriptor count scans0..511, finite one child per mode, no general sandbox guarantee','Argument arrays/varargs are valid standard calls; no-read-varargs property inspected in source, not UB calls without terminator','Mac plain+ASan/UBSan, no TSan/LeakSanitizer; six objects compile-only for three SDKs','No MRI/VM/apps/simulator/device/game execution or product edits']};(out/'receipt.json').write_text(json.dumps(r,indent=2)+'\n');print(json.dumps({'status':r['status'],'failure':failure,'cases':len(cases),'receipt':str(out/'receipt.json')}));return r['status']!='pass'
if __name__=='__main__':raise SystemExit(main())
