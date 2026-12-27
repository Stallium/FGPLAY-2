#!/usr/bin/env python3
"""Real host-directory header, disposable macOS children, source-order inspection only."""
import argparse,datetime,hashlib,json,subprocess,sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[5]
APP=ROOT/'Scripts/Support/isolated-mri-prototype/app'
HEADER=APP/'host-directory.h'
SOURCE=Path(__file__).with_name('host-directory-host.cpp')
CASES=['early-capture','double-capture','sessions-a-b','renamed-host','quiescent-retry',
       'destructor-no-restore','closed-stdin','closed-stdout','closed-stderr','closed-all',
       'closed-backup','stale-backup','fd-exhaustion','destructor-stale-unused',
       'destructor-stale-busy','legacy-late-baseline']
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def inspect_order(path):
 text=path.read_text();init=text.split('bool EngineHost::init(int argc, char *argv[]) {',1)[1].split('bool EngineHost::loadGame',1)[0]
 # Lexical inspection of the concrete patched source, not compiled execution.
 assert init.index('mkxp_waitForGamePath();')<init.index('hostDirectory_.capture()')<init.index('initSDLLibs()')<init.index('mkxp_fs::setCurrentDirectory(dataDir_)')
 teardown=text.split('static void completeEngineHostTeardown(EngineHost &host) noexcept {',1)[1].split('/* SDL',1)[0]
 assert teardown.index('shutdownEngineHostAndSDLOnMain')<teardown.index('host.restoreHostDirectory();')<teardown.index('mkxp_setEngineTeardownCompleted();')
 shutdown=text.split('static void shutdownEngineHostAndSDLOnMain(void *context) noexcept {',1)[1].split('static void completeEngineHostTeardown',1)[0]
 assert shutdown.index('host->shutdown();')<shutdown.index('shutdownSDLLibs();')
 restore=text.split('void EngineHost::restoreHostDirectory() noexcept {',1)[1].split('static void shutdownEngineHostAndSDLOnMain',1)[0]
 assert 'rgssQuiescent && rpgmrCanRestoreHostDirectory()' in restore and 'rpgmrQuarantineLauncher();' in restore
 image=(APP/'session-image.cpp').read_text().split('bool rpgmrCanRestoreHostDirectory()',1)[1]
 assert 'return !imageStarted;' in image
 return {'source':str(path),'sourceSHA256':sha(path),'lexicalOrderChecks':True,'compiledOrExecutedEngineHost':False,'imageGateSourceSHA256':sha(APP/'session-image.cpp')}
def main():
 parser=argparse.ArgumentParser(description=__doc__)
 parser.add_argument('--workdir',required=True,type=Path)
 parser.add_argument('--header',type=Path,default=HEADER)
 parser.add_argument('--cases',nargs='+',choices=CASES,default=CASES)
 parser.add_argument('--expect-old-destructor',action='store_true',help='Only frozen negative header controls, expected foreign-FD close')
 parser.add_argument('--patched-main',type=Path,help='Inspect exact source order; no EngineHost execution')
 args=parser.parse_args();out=args.workdir.resolve();out.mkdir(parents=True,exist_ok=False);frozen=out/'frozen';frozen.mkdir();header=args.header.resolve()
 tracked=[header,SOURCE,APP/'session-scope.h',Path(__file__).resolve()];pins={str(p):sha(p) for p in tracked}
 for p in tracked:(frozen/p.name).write_bytes(p.read_bytes())
 results=[]
 for variant,flags in [('plain',[]),('asan-ubsan',['-fsanitize=address,undefined','-fno-sanitize-recover=all','-fno-omit-frame-pointer'])]:
  binary=out/('host-directory-'+variant)
  cmd=['xcrun','clang++','-std=c++14','-Wall','-Wextra','-Werror',*flags,'-I',str(header.parent),'-I',str(APP),str(SOURCE),'-o',str(binary)]
  c=subprocess.run(cmd,capture_output=True,text=True,timeout=30);(out/(variant+'-build.stdout')).write_text(c.stdout);(out/(variant+'-build.stderr')).write_text(c.stderr);results.append({'kind':'build','variant':variant,'exitCode':c.returncode,'passed':c.returncode==0,'command':cmd})
  if c.returncode:continue
  for case in args.cases:
   folder=out/(variant+'-'+case);folder.mkdir();cmd=[str(binary),case,str(folder),'old' if args.expect_old_destructor else 'fixed'];c=subprocess.run(cmd,capture_output=True,text=True,timeout=10)
   (folder/'stdout.log').write_text(c.stdout);(folder/'stderr.log').write_text(c.stderr)
   clean=not any(x in c.stderr for x in ['ERROR: AddressSanitizer','runtime error:','ERROR: LeakSanitizer'])
   results.append({'kind':'case','variant':variant,'case':case,'exitCode':c.returncode,'command':cmd,'passed':c.returncode==0 and clean and 'CASE_COMPLETE' in c.stderr,'sanitizerClean':clean,'stdout':str((folder/'stdout.log').relative_to(out)),'stderr':str((folder/'stderr.log').relative_to(out))})
 stable=all(sha(p)==pins[str(p)] for p in tracked);order=inspect_order(args.patched_main.resolve()) if args.patched_main else None
 r={'timeUTC':datetime.datetime.now(datetime.timezone.utc).isoformat(),'pins':pins,'sourceStable':stable,'results':results,'allExpectedOutcomes':stable and all(x['passed'] for x in results),'oldDestructorNegativeMode':args.expect_old_destructor,'sourceOrderInspection':order,'scope':'Actual headers, disposable macOS processes; no MRI/EngineHost/app/game/sim/device/UI execution','productionAcceptance':False,'binaryHashes':{p.name:sha(p) for p in out.glob('host-directory-*') if p.is_file()}}
 (out/'receipt.json').write_text(json.dumps(r,indent=2)+'\n');print(json.dumps({'allExpectedOutcomes':r['allExpectedOutcomes'],'cases':sum(x['kind']=='case' for x in results),'sourceStable':stable,'evidence':str(out)},indent=2));return 0 if r['allExpectedOutcomes'] else 1
if __name__=='__main__':sys.exit(main())
