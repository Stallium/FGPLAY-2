#!/usr/bin/env python3
"""Frozen creator promotion fixture: two child CLIs, no VM/app/device."""
from pathlib import Path
import subprocess,hashlib,json,shutil,re,os,sys
HERE=Path(__file__).resolve().parent
REPO=HERE.parents[4]
OUT=Path(sys.argv[1]).resolve() if len(sys.argv)>1 else REPO/'output/bloque2-resume-2026-10-02/stdio-creators-native/promotion-run-1'
F=OUT/'frozen'
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
pins=json.loads((OUT/'pins.json').read_text())
assert all(sha(F/n)==h for n,h in pins.items())
for n in ['caller-api.h','caller.c','host.c','run.py']:shutil.copy2(HERE/n,F/n)
exports=['rpgmr_session_stdio_initialize','rpgmr_session_stdio_destroy','rpgmr_session_stdio_stream','fixture_api']
(F/'exports.txt').write_text('\n'.join('_'+x for x in exports)+'\n')
receipt={'status':'frozen','scope':'macOS own child CLIs and RTLD_LOCAL image; no MRI/apps/devices','frozenSHA256':{p.name:sha(p) for p in F.iterdir() if p.is_file()},'calls':[],'cases':[],'limits':['Promotion is not atomic with kernel allocation; no transient visibility test','Not an arbitrary FD ownership registry or filesystem sandbox','Only finite loopback connections within these children','No MRI/app/device/TSan validation']}
def save():(OUT/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
def call(cmd,tag,env=None):
 z=subprocess.run(list(map(str,cmd)),capture_output=True,env=env,timeout=60)
 (OUT/(tag+'.stdout.txt')).write_bytes(z.stdout);(OUT/(tag+'.stderr.txt')).write_bytes(z.stderr)
 receipt['calls'].append({'command':list(map(str,cmd)),'exit':z.returncode,'stdout':tag+'.stdout.txt','stderr':tag+'.stderr.txt'});save()
 if z.returncode:raise RuntimeError(tag+' exit='+str(z.returncode))
 return z.stdout.decode()
save()
try:
 for variant,sanitizers in [('plain',[]),('asan-ubsan',['-fsanitize=address,undefined','-fno-omit-frame-pointer'])]:
  case=OUT/variant;case.mkdir(exist_ok=False);(case/'fixtures').mkdir()
  flags=['xcrun','clang','-std=c11','-O2','-g','-Wall','-Wextra','-Werror',*sanitizers]
  for src,obj in [('session-stdio-interpose.c','adapter.o'),('caller.c','caller.o'),('host.c','host.o')]:call(flags+['-fvisibility=hidden','-I'+str(F),'-c',F/src,'-o',case/obj],variant+'-compile-'+obj)
  image=case/'adapter.dylib';host=case/'host'
  call(flags+['-dynamiclib',case/'adapter.o',case/'caller.o','-Wl,-exported_symbols_list,'+str(F/'exports.txt'),'-o',image],variant+'-link-image')
  call(flags+[case/'host.o','-o',host],variant+'-link-host')
  imp=call(['xcrun','nm','-u',image],variant+'-imports');caller=call(['xcrun','nm','-u',case/'caller.o'],variant+'-caller-imports');exp=call(['xcrun','nm','-gU',image],variant+'-exports')
  for symbol in ['open','openat','pipe','socket','accept','fopen','fopen$DARWIN_EXTSN','freopen','fileno','close','read','write','dup2','fcntl','fflush','fclose']:
   assert any(l.split()[-1]=='_'+symbol for l in caller.splitlines() if l.split()),symbol+' caller import'
   assert not any(l.split()[-1]=='_'+symbol for l in imp.splitlines() if l.split()),symbol+' image import'
  assert {l.split()[-1] for l in exp.splitlines() if l.split()}=={'_'+x for x in exports}
  env={'PATH':'/usr/bin:/bin','LANG':'C','LC_ALL':'C'}
  if sanitizers:env.update(ASAN_OPTIONS='detect_leaks=0:halt_on_error=1',UBSAN_OPTIONS='halt_on_error=1:print_stacktrace=1')
  stdout=call([host,image,case/'fixtures'],variant+'-run',env);assert 'CREATORS_RESULT PASS' in stdout
  receipt['cases'].append({'variant':variant,'pass':True,'hostSHA256':sha(host),'dylibSHA256':sha(image),'stdout':stdout});save();print(variant,stdout,flush=True)
 receipt['status']='pass'
except Exception as error:receipt['status']='fail';receipt['failure']=repr(error)
finally:
 receipt['frozenUnchanged']=all(sha(F/n)==h for n,h in receipt['frozenSHA256'].items());save()
print(receipt['status'],OUT/'receipt.json',flush=True)
raise SystemExit(0 if receipt['status']=='pass' else 1)
