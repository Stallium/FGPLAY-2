#!/usr/bin/env python3
import argparse,hashlib,json,shutil,subprocess,time
from pathlib import Path
HERE=Path(__file__).resolve().parent
ROOT=HERE.parents[4]
SRC=ROOT/'ThirdParty/mkxp-z-apple-mobile/src'
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def piece(text,start,end):
 if text.count(start)!=1:raise RuntimeError('Start anchor not unique: '+start)
 a=text.index(start);b=text.index(end,a);return text[a:b]
def call(cmd,stem):
 start=time.monotonic();r=subprocess.run([str(c) for c in cmd],capture_output=True,timeout=60)
 stem.with_suffix('.stdout.txt').write_bytes(r.stdout);stem.with_suffix('.stderr.txt').write_bytes(r.stderr)
 return {'command':[str(c) for c in cmd],'exit':r.returncode,'seconds':time.monotonic()-start,'stdout':str(stem.with_suffix('.stdout.txt')),'stderr':str(stem.with_suffix('.stderr.txt'))}
def main():
 ap=argparse.ArgumentParser();ap.add_argument('--output',type=Path,required=True);a=ap.parse_args()
 if a.output.exists():ap.error('New output required')
 sources=[SRC/p for p in ['runtime-session-options.h','app_bridge.h','app_bridge.cpp','main.cpp','display/graphics.cpp','audio/soundemitter.cpp','net/net.cpp']]+[HERE/'run.py',HERE/'test.cpp',HERE/'README.md']
 before={str(p):sha(p) for p in sources}
 out=a.output.resolve();out.mkdir(parents=True);f=out/'frozen';f.mkdir()
 for p in sources:shutil.copy2(p,f/(p.name))
 (f/'TargetConditionals.h').write_text('#ifndef TARGET_OS_IPHONE\n#define TARGET_OS_IPHONE 0\n#endif\n')
 bridge=(SRC/'app_bridge.cpp').read_text();main=(SRC/'main.cpp').read_text();audio=(SRC/'audio/soundemitter.cpp').read_text();net=(SRC/'net/net.cpp').read_text();graphics=(SRC/'display/graphics.cpp').read_text()
 declarations=piece(bridge,'static std::mutex s_compatibilityMutex;','// Debug: tint')
 if bridge.index('RPGMRRuntimeSessionOptions mkxp_copyRuntimeSessionOptions()')>bridge.index('extern \"C\" {'):raise RuntimeError('C++ snapshot getter is inside C linkage block')
 methods=piece(bridge,'RPGMRRuntimeSessionOptions mkxp_copyRuntimeSessionOptions()', 'extern \"C\" {')+piece(bridge,'void mkxp_applySessionConfig(const MKXPSessionConfig *config)', 'const char *mkxp_getActualEngineVersion')
 limiter=piece(main,'#if TARGET_OS_IPHONE\n  const bool enableOutputLimiter', '  const bool hasOutputLimiter')
 gfx=piece(graphics,'static bool usesCertifiedRealideaInitialFramebuffer()', '#define IOS_CHECK_PAUSE')
 netrefresh=piece(net,'void mkxp_net::refreshNetworkPolicyFromEnvironment()', 'bool mkxp_net::certifiedOfflineNetworkPolicyActive()')
 diag=piece(audio,'#if TARGET_OS_IPHONE\n\tconst auto runtimeOptions', '\tresamplerExtensionAvailable =')
 resampler=piece(audio,'#if TARGET_OS_IPHONE\n\t\tstd::string requested', '\t\tint bestRank =')
 attestation=piece(main,'  attestationContext.networkPolicy =', '  attestationContext.actualEngineVersion =')
 prefix='''#include "runtime-session-options.h"
#include "app_bridge.h"
#include <atomic>
#include <mutex>
#include <cstring>
#include <cstdlib>
#include <algorithm>
#include <utility>
#define DEF_SCREEN_W 640
#define DEF_SCREEN_H 480
extern "C" {
void mkxp_setManagedConfigDir(const char *) {}
void mkxp_setUserDataDirectory(const char *) {}
void mkxp_setGameContentFingerprint(const char *) {}
const char *mkxp_getGameContentFingerprint(void) {return "fixture-fingerprint";}
void mkxp_setActiveRubyVersion(MKXPRubyVersion) {}
void mkxp_setSyntaxTransformMode(MKXPSyntaxTransformMode) {}
void mkxp_setFixedFramerate(int) {}
void mkxp_applyPerGameSettings(MKXPVerticalAlignment,bool) {}
void mkxp_setUseInGameKeyboard(bool) {}
}
static std::string attestationString(const char *s){return s?s:"";}
namespace mkxp_net { void refreshNetworkPolicyFromEnvironment(); }
static std::atomic<bool> sCertifiedOfflineNetworkPolicy{false};
'''
 generated=prefix+declarations+methods+gfx+netrefresh+'\nstatic bool fixtureLimiter() {\n'+limiter+'return enableOutputLimiter;\n}\n'
 generated+='struct FixtureAudio {bool diagnostics;std::string resampler;};\nstatic FixtureAudio fixtureAudio() {bool audioDiagnosticsEnabled=false;\n'+diag+resampler+'return {audioDiagnosticsEnabled,requested};\n}\n'
 generated+='struct FixtureAttestation {int networkPolicy;std::string certifiedProfileIdentifier,gameContentFingerprint,audioOutputLimiter,audioEffectResampler,audioDiagnostics;};\nstatic FixtureAttestation fixtureAttestation(const RPGMRRuntimeSessionOptions &runtimeOptions) {FixtureAttestation attestationContext;\n'+attestation+'return attestationContext;\n}\n'
 (f/'extracted.cpp').write_text(generated)
 (f/'extraction.json').write_text(json.dumps({'exactFragments':['declarations','mkxp_copyRuntimeSessionOptions + mkxp_applySessionConfig','graphics helpers','net refresh','limiter selector','audio snapshot/diagnostics/resampler selector + lowercase','attestation five assignments + intervening fingerprint'], 'stubs':['other engine setters no-op','fingerprint getter fixed value','TargetConditionals forces iOS branch under macOS fixture','audio/device/render consumers isolated: no OpenAL/SDL calls','minimal attestation context fields; builder serialization not executed']},indent=2)+'\n')
 calls=[];cases=[];failure=None
 try:
  for mode,flags in [('plain',[]),('asan-ubsan',['-fsanitize=address,undefined','-fno-omit-frame-pointer']),('tsan',['-fsanitize=thread'])]:
   for branch,defs in [('private',['-DRPGMR_DYNAMIC_SESSION=1']),('legacy',[])]:
    binary=out/(mode+'-'+branch)
    build=call(['xcrun','clang++','-std=c++14','-Wall','-Wextra','-Werror','-UTARGET_OS_IPHONE','-DTARGET_OS_IPHONE=1',*defs,*flags,'-I',f,f/'test.cpp','-o',binary],out/(mode+'-'+branch+'-build'));calls.append(build)
    if build['exit']:raise RuntimeError('Compilation failure '+mode+' '+branch)
    run=call([binary],out/(mode+'-'+branch+'-run'));calls.append(run)
    good=run['exit']==0 and 'OWNED_OPTIONS PASS' in Path(run['stdout']).read_text() and not Path(run['stderr']).read_text()
    cases.append({'mode':mode,'branch':branch,'pass':good,'call':run})
    if not good:raise RuntimeError('First behavior failure '+mode+' '+branch)
  # Discriminating control: real extracted apply with exactly one assignment
  # removed. No mutation of production. Required tuple must reject it.
  needle='    options.audioDiagnostics = config->audioDiagnosticsEnabled;'
  if generated.count(needle)!=1:raise RuntimeError('Negative control anchor not unique')
  negative=out/'negative';negative.mkdir()
  for p in f.iterdir():
   if p.is_file():shutil.copy2(p,negative/p.name)
  (negative/'extracted.cpp').write_text(generated.replace(needle,'    // CONTROL: omitted diagnostics assignment'))
  binary=out/'negative-omitted-field'
  build=call(['xcrun','clang++','-std=c++14','-Wall','-Wextra','-Werror','-UTARGET_OS_IPHONE','-DTARGET_OS_IPHONE=1','-DRPGMR_DYNAMIC_SESSION=1','-I',negative,negative/'test.cpp','-o',binary],out/'negative-build');calls.append(build)
  if build['exit']:raise RuntimeError('Negative fixture did not compile')
  run=call([binary],out/'negative-run');calls.append(run)
  good=run['exit']==42 and 'CHECK_FAILED' in Path(run['stderr']).read_text()
  cases.append({'mode':'plain','branch':'negative-omitted-diagnostics','pass':good,'call':run})
  if not good:raise RuntimeError('Negative control unexpectedly passed')
 except Exception as e:failure=repr(e)
 unchanged={p:{'before':h,'after':sha(Path(p)),'unchanged':h==sha(Path(p))} for p,h in before.items()}
 passed=not failure and len(cases)==7 and all(c['pass'] for c in cases) and all(i['unchanged'] for i in unchanged.values())
 (out/'receipt.json').write_text(json.dumps({'status':'pass' if passed else 'fail','failure':failure,'cases':cases,'calls':calls,'inputs':unchanged,'getterBeforeCLinkage':bridge.index('RPGMRRuntimeSessionOptions mkxp_copyRuntimeSessionOptions()')<bridge.index('extern \"C\" {'),'frozen':{p.name:sha(p) for p in f.iterdir() if p.is_file()},'limits':['Native macOS CLI children only; iOS preprocessor branch selected with TargetConditionals stub','Methods/consumer fragments extracted exactly; other engine setters and platform systems stubbed','Not full engine/app/binding/attestation canonical builder/guest ENV adoption','Negative control removes one field assignment from extraction only']},indent=2)+'\n');print(out/'receipt.json');return 0 if passed else 1
if __name__=='__main__':raise SystemExit(main())
