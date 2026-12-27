#!/usr/bin/env python3
"""Real session-scope header; deterministic negative ownership cases in disposable macOS children."""
import argparse
import datetime
import hashlib
import json
from pathlib import Path
import signal
import subprocess
import sys

ROOT=Path(__file__).resolve().parents[5]
HEADER=ROOT/'Scripts/Support/isolated-mri-prototype/app/session-scope.h'
SOURCE=Path(__file__).with_name('session-scope-host.cpp')
CASES=['env-host-write','signal-host-handler','stdio-host-reopen','cwd-late-snapshot',
       'cwd-early-control','closed-baseline-stdin','closed-baseline-stdout',
       'closed-baseline-stderr','closed-baseline-all','closed-backup-abort']
def sha(path): return hashlib.sha256(path.read_bytes()).hexdigest()
def main():
 parser=argparse.ArgumentParser(description=__doc__)
 parser.add_argument('--workdir',type=Path,required=True,help='Fresh evidence directory; refuses overwrite')
 args=parser.parse_args();out=args.workdir.resolve();out.mkdir(parents=True,exist_ok=False)
 frozen=out/'frozen';frozen.mkdir()
 tracked=[HEADER,SOURCE,Path(__file__).resolve()];pins={str(p):sha(p) for p in tracked}
 for p in tracked:(frozen/p.name).write_bytes(p.read_bytes())
 results=[]
 for variant,flags in [('plain',[]),('asan-ubsan',['-fsanitize=address,undefined','-fno-sanitize-recover=all','-fno-omit-frame-pointer'])]:
  binary=out/('scope-'+variant)
  cmd=['xcrun','clang++','-std=c++14','-Wall','-Wextra','-Werror','-pthread',*flags,'-I',str(HEADER.parent),str(SOURCE),'-o',str(binary)]
  build=subprocess.run(cmd,capture_output=True,text=True,timeout=30)
  (out/(variant+'-build.stdout')).write_text(build.stdout);(out/(variant+'-build.stderr')).write_text(build.stderr)
  results.append({'kind':'build','variant':variant,'command':cmd,'exitCode':build.returncode,'passed':build.returncode==0})
  if build.returncode:continue
  for name in CASES:
   if variant=='asan-ubsan' and name=='closed-backup-abort':continue # explicit abort is not a memory-safety probe
   folder=out/(variant+'-'+name);folder.mkdir();expected=-signal.SIGABRT if name=='closed-backup-abort' else 0
   # No test mutates parent ENV/cwd/fds/signals; each child owns its temporary files.
   executed=subprocess.run([str(binary),name,str(folder)],capture_output=True,text=True,timeout=10)
   (folder/'stdout.log').write_text(executed.stdout);(folder/'stderr.log').write_text(executed.stderr)
   marker=('EXPECT_ABORT' if name=='closed-backup-abort' else 'CASE_COMPLETE') in executed.stderr
   sanitizer_clean=not any(x in executed.stderr for x in ['ERROR: AddressSanitizer','runtime error:','ERROR: LeakSanitizer'])
   results.append({'kind':'case','variant':variant,'case':name,'command':[str(binary),name,str(folder)],
                   'exitCode':executed.returncode,'expectedExitCode':expected,'markerObserved':marker,
                   'sanitizerClean':sanitizer_clean,'passed':executed.returncode==expected and marker and sanitizer_clean,
                   'stdout':str((folder/'stdout.log').relative_to(out)),'stderr':str((folder/'stderr.log').relative_to(out)),
                   'semanticResult':'Expected current ownership loss or controlled abort reproduced; not a production acceptance PASS' if name!='cwd-early-control' else 'Early-boundary control restored host cwd; no EngineHost integration'})
 stable=all(sha(p)==pins[str(p)] for p in tracked)
 receipt={'timeUTC':datetime.datetime.now(datetime.timezone.utc).isoformat(),'actualProductionHeaderIncluded':str(HEADER),
          'pins':pins,'sourceStable':stable,'results':results,'allExpectedOutcomes':stable and all(r['passed'] for r in results),
          'scope':'Disposable macOS C++ children, real header, no Ruby/engine/app/game/device/simulator/UI',
          'parentHostStateModified':False,'negativeFindingsAreNotFixes':True,
          'binaryHashes':{p.name:sha(p) for p in out.glob('scope-*') if p.is_file()}}
 (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
 print(json.dumps({'allExpectedOutcomes':receipt['allExpectedOutcomes'],'caseCount':sum(r['kind']=='case' for r in results),'sourceStable':stable,'evidence':str(out)},indent=2))
 return 0 if receipt['allExpectedOutcomes'] else 1
if __name__=='__main__':sys.exit(main())
