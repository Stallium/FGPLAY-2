#!/usr/bin/env python3
"""Separate ordinary-header caller → real image-local stdio adapter proof (Mac children)."""
from pathlib import Path
import argparse,hashlib,json,os,re,shutil,subprocess,time
HERE=Path(__file__).resolve().parent;ROOT=HERE.parents[4];MODULE=ROOT/'Scripts/Support/isolated-mri-prototype'
WRAPPERS='__stdinp __stdoutp __stderrp read write close dup dup2 fcntl lseek select poll fileno fdopen freopen fclose fflush fstat fsync ftruncate isatty ioctl readv writev pread pwrite tcgetattr tcsetattr vprintf printf puts putchar getchar getchar_unlocked putchar_unlocked perror vscanf scanf'.split()
EXPORTS=['rpgmr_session_stdio_initialize','rpgmr_session_stdio_stream','rpgmr_session_stdio_destroy','rpgmr_stdio_interpose_probe']
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def canonical(symbol):return symbol.lstrip('_').split('$')[0]
def main():
 ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--output',type=Path,required=True);args=ap.parse_args();out=args.output.resolve()
 if out.exists():raise SystemExit('Refuse existing output')
 out.mkdir(parents=True);frozen=out/'frozen';frozen.mkdir();sources=[MODULE/n for n in ['session-stdio.c','session-stdio.h','session-stdio-interpose.c']]+[HERE/n for n in ['interpose-probe.c','interpose-host.c','interpose-run.py']]
 before={str(p):sha(p) for p in sources}
 for p in sources:shutil.copy2(p,frozen/p.name)
 (frozen/'exports.txt').write_text('\n'.join('_'+n for n in EXPORTS)+'\n')
 receipt={'status':'running','scope':'Standalone Mac image-local adapter with ordinary-header separately compiled caller; no MRI/app','calls':[],'cases':[],'sourceSHA256':before,'wrapper_symbols':WRAPPERS,'expected_exports':EXPORTS,'limits':['No arbitrary open/fopen/regular FILE coverage','No pselect/ioctl-noarg/fileno_unlocked/syscall18 coverage','No TSan or concurrent adapter disposal in this test','ASan/UBSan child _exit preserves deliberately pending host FILE buffers; no leak-detector-at-exit claim','No MRI/app/simulator/game/user data']}
 def call(cmd,tag,timeout=15,env=None):
  start=time.monotonic()
  try:r=subprocess.run(cmd,capture_output=True,timeout=timeout,env=env);code=r.returncode;stdout=r.stdout;stderr=r.stderr;timed=False
  except subprocess.TimeoutExpired as e:code=None;stdout=e.stdout or b'';stderr=e.stderr or b'';timed=True
  (out/(tag+'.stdout.txt')).write_bytes(stdout);(out/(tag+'.stderr.txt')).write_bytes(stderr);item={'command':[str(x) for x in cmd],'exit':code,'timeout':timed,'seconds':round(time.monotonic()-start,3),'stdout':tag+'.stdout.txt','stderr':tag+'.stderr.txt'};receipt['calls'].append(item);return code,stdout.decode(errors='replace'),stderr.decode(errors='replace')
 try:
  for variant,flags in [('plain',[]),('asan-ubsan',['-fsanitize=address,undefined','-fno-omit-frame-pointer'])]:
   case=out/variant;case.mkdir();adapter=case/'adapter.o';probe=case/'caller-probe.o';image=case/'adapter.dylib';host=case/'host';work=case/'work';work.mkdir()
   for source,obj in [('session-stdio-interpose.c',adapter),('interpose-probe.c',probe)]:
    code,_,_=call(['xcrun','clang','-O2','-g','-fvisibility=hidden',*flags,'-I'+str(frozen),'-c',str(frozen/source),'-o',str(obj)],variant+'-compile-'+source)
    if code!=0:raise RuntimeError('Compile '+source)
   code,probeNM,_=call(['nm','-u',str(probe)],variant+'-caller-imports');assert code==0
   folded=bool(re.search(r'\b_puts$',probeNM,re.M)) and not bool(re.search(r'\b_printf$',probeNM,re.M));assert folded,'ordinary caller must import puts and never printf after literal fold'
   code,_,_=call(['xcrun','clang','-dynamiclib',*flags,str(adapter),str(probe),'-Wl,-exported_symbols_list,'+str(frozen/'exports.txt'),'-o',str(image)],variant+'-link')
   if code!=0:raise RuntimeError('Link adapter')
   code,_,_=call(['xcrun','clang','-O2','-g',*flags,str(frozen/'interpose-host.c'),'-o',str(host)],variant+'-host-build');assert code==0
   code,exports,_=call(['nm','-gU',str(image)],variant+'-exports');assert code==0
   code,imports,_=call(['nm','-u',str(image)],variant+'-imports');assert code==0
   exportNames=[x.split()[-1] for x in exports.splitlines() if x.split()];importNames=[x.split()[-1] for x in imports.splitlines() if x.split()];target={canonical('_'+x) for x in WRAPPERS}
   badExports=[x for x in exportNames if canonical(x) in target];badImports=[x for x in importNames if canonical(x) in target];exact=set(exportNames)=={'_'+x for x in EXPORTS};assert exact and not badExports and not badImports,{'exports':exportNames,'badImports':badImports}
   code,dyld,_=call(['xcrun','dyld_info','-imports','-exports',str(image)],variant+'-dyld');assert code==0
   # Record dyld raw evidence; nm exact symbol gates independently verify binding.
   env={'PATH':'/usr/bin:/bin','LANG':'C','LC_ALL':'C'}
   if flags:env.update(ASAN_OPTIONS='detect_leaks=0:halt_on_error=1',UBSAN_OPTIONS='halt_on_error=1:print_stacktrace=1')
   code,stdout,stderr=call([str(host),str(image),str(work)],variant+'-run',env=env)
   data={p.name:p.read_bytes().decode(errors='replace') for p in work.iterdir() if p.is_file()}
   expected={'host-in':'HOST_INPUT','host-out':'HOST_OUT_BASE','host-err':'HOST_ERR_BASE','host-open-during':'HOST_LATER','session-out':'folded-printf\nraw-out\nvector-out\n','session-err':'fprintf-stderr=17\nperror-probe: No such file or directory\nraw-err\n','session-reopen':'reopened\ndup2-stderr=1\nduplicate\nafter-fclose-reopen\n','session-in':'G42 word\nRAWV'}
   matches={name:data.get(name)==value for name,value in expected.items()}
   passed=code==0 and 'INTERPOSE_RESULT PASS' in stdout and all(matches.values()) and not re.search(r'AddressSanitizer|runtime error:',stderr)
   receipt['cases'].append({'variant':variant,'pass':passed,'exit':code,'stdout':stdout,'stderr':stderr,'folded_printf_import_puts':folded,'exports_exact':exact,'private_wrapper_imports':badImports,'private_wrapper_exports':badExports,'file_matches':matches,'files':{p.name:{'sha256':sha(p),'bytes':p.stat().st_size} for p in work.iterdir() if p.is_file()},'module_sha256':sha(image),'caller_object_sha256':sha(probe),'host_sha256':sha(host)})
   if not passed:raise RuntimeError('Behavioral case failed '+variant)
  receipt['status']='pass'
 except Exception as e:receipt['status']='fail';receipt['failure']=repr(e)
 finally:
  receipt['inputs']={str(p):{'before':before[str(p)],'after':sha(p),'unchanged':before[str(p)]==sha(p)} for p in sources};receipt['frozen']={p.name:sha(p) for p in frozen.iterdir()}
  if not all(x['unchanged'] for x in receipt['inputs'].values()):receipt['status']='fail';receipt['source_changed']=True
  (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
 print(receipt['status'],out/'receipt.json');return 0 if receipt['status']=='pass' else 1
if __name__=='__main__':raise SystemExit(main())
