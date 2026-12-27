#!/usr/bin/env python3
"""Exact cursor methods and process wait prelude, SDL stubs; no app/sim/game."""
import argparse,datetime,difflib,hashlib,importlib.util,json,os,re,shutil,subprocess
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
FIXTURE=ROOT/'Tests/Fixtures/NativeCursorDeadline/cursor_deadline.cpp'
BEFORE=ROOT/'output/bloque2-resume-2026-10-03/cursor-deadline/before'
spec=importlib.util.spec_from_file_location('extract',ROOT/'Scripts/ios-engine/test-resource-disposal.py');extract=importlib.util.module_from_spec(spec);spec.loader.exec_module(extract)
CASES=['idle-boundary','renew-499','preference-grace','outside-screen','instances-A-B','wrap-uint64','loop-idle','loop-continuous','loop-filtered','wait-merge','request-wake','atomic-getter']
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def main():
 ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--output',type=Path,required=True);args=ap.parse_args();out=args.output.resolve()
 if out.exists():ap.error('New output required')
 out.mkdir(parents=True);records=[];checks=[];failure=None;pins={};extractions=[]
 paths=[FIXTURE,Path(__file__).resolve(),ROOT/'Scripts/ios-engine/test-resource-disposal.py']
 for engine in ['mkxp-z-apple-mobile','mkxp-z']:
  paths.extend(ROOT/'ThirdParty'/engine/'src'/f'eventthread.{ext}' for ext in ['cpp','h'])
  paths.extend(BEFORE/'ThirdParty'/engine/'src'/f'eventthread.{ext}' for ext in ['cpp','h'])
 frozen=out/'frozen';frozen.mkdir()
 for i,p in enumerate(paths):pins[str(p)]=sha(p);shutil.copy2(p,frozen/(str(i)+'-'+p.name))
 def call(command,label,timeout=15,env=None):
  environment={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin'};environment.update(env or {})
  try:r=subprocess.run(list(map(str,command)),capture_output=True,timeout=timeout,env=environment);stdout=r.stdout;stderr=r.stderr;code=r.returncode;timed=False
  except subprocess.TimeoutExpired as error:stdout=error.stdout or b'';stderr=error.stderr or b'';code=None;timed=True
  op=out/(label+'.stdout.txt');ep=out/(label+'.stderr.txt');op.write_bytes(stdout);ep.write_bytes(stderr)
  return {'command':list(map(str,command)),'exit':code,'timeout':timed,'stdout':str(op),'stderr':str(ep)}
 try:
  for engine in ['mkxp-z-apple-mobile','mkxp-z']:
   src=ROOT/'ThirdParty'/engine/'src/eventthread.cpp';header=src.with_suffix('.h');s=src.read_text();h=header.read_text();old=(BEFORE/'ThirdParty'/engine/'src/eventthread.cpp').read_text();oldh=(BEFORE/'ThirdParty'/engine/'src/eventthread.h').read_text()
   process=extract.function(s,'void EventThread::process(RGSSThreadData &rtData)');start=process.index('        expireCursorTimer(cursorInWindow, gameScreen);');end=process.index('        /* Preselect',start) if engine.endswith('mobile') else process.index('#ifndef MKXPZ_BUILD_XCODE',start)
   loop=process[start:end];expiry='expireCursorTimer(cursorInWindow, gameScreen);'
   methodSignatures=['void EventThread::cursorTimer()','void EventThread::expireCursorTimer(bool inWindow, const SDL_Rect &screen)','int EventThread::cursorWaitTimeout() const','void EventThread::updateCursorState(bool inWindow,','bool EventThread::getShowCursor() const','void EventThread::requestShowCursor(bool mode)']
   bodies=[extract.function(s,x) for x in methodSignatures]
   wait='rpgmrWaitEvent' if 'rpgmrWaitEvent' in loop else 'SDL_WaitEvent'
   assert loop.count(expiry)==2 and loop.index(expiry)<loop.index(wait)<loop.rindex(expiry)<loop.index('continue;')
   assert not any(x in s for x in ['hideCursorTimerID','cursorTimerCallback','SDL_AddTimer','SDL_RemoveTimer'])
   assert 'std::atomic<bool> showCursor;' in h and 'showCursor.store(event.user.code != 0, std::memory_order_relaxed);' in s
   assert s.count('showCursor.load(std::memory_order_relaxed)')==2 and s.count('showCursor.store(')==1
   oldnegative={'timerIDPresent':'hideCursorTimerID' in old,'callbackPresent':'cursorTimerCallback' in old,'noExpiry':expiry not in old,'nonAtomicPreference':'std::atomic<bool> showCursor;' not in oldh}
   assert all(oldnegative.values())
   checks.append({'engine':engine,'currentStructuralGates':True,'originalNegativeStructuralGates':oldnegative,'loopExpiryBeforeAllTimeoutAndFilteredContinues':True})
   declarations=[]
   for name in ['showCursor','cursorMotionTicks','cursorGraceActive']:
    matches=re.findall(r'^\s*(?:std::atomic<bool>|uint64_t|bool)\s+'+name+r'[^;]*;',h,re.M);assert len(matches)==1;declarations.append(matches[0].strip())
   cls='class EventThread{public:\n'+ '\n'.join(declarations)+'\nEventThread():showCursor(false){}\nstruct Mouse{int x,y;};static Mouse mouseState;static int mouseStateLock;bool controlEnabled=false;uint64_t settingsChordStartedTicks=0;unsigned delivered=0;\nvoid cursorTimer();void expireCursorTimer(bool,const SDL_Rect &);int cursorWaitTimeout()const;void updateCursorState(bool,const SDL_Rect &);bool getShowCursor()const;void requestShowCursor(bool);void applyPreference(bool);void iterate(unsigned,bool);\n};\n'
   folder=out/engine;folder.mkdir();(folder/'cursor-class.inc').write_text(cls);(folder/'cursor-methods.inc').write_text('\n\n'.join(bodies)+'\n');(folder/'cursor-loop.inc').write_text(loop);(folder/'cursor-preference.inc').write_text('showCursor.store(event.user.code != 0, std::memory_order_relaxed);\n')
   extractions.append({'engine':engine,'methods':[{'signature':n,'sha256':hashlib.sha256(b.encode()).hexdigest(),'line':s[:s.index(b)].count('\n')+1}for n,b in zip(methodSignatures,bodies)],'loopSHA':sha(folder/'cursor-loop.inc'),'loopLine':s[:s.index(loop)].count('\n')+1,'realFieldDeclarations':declarations})
   variants=[('mobile-ios',1,0),('mobile-desktop',0,0)] if engine.endswith('mobile') else [('desktop',0,1)]
   for variant,ios,desktop in variants:
    flags=['-UTARGET_OS_IPHONE','-DTARGET_OS_IPHONE='+str(ios),'-DCURSOR_DESKTOP_ENGINE='+str(desktop)]
    modes=[('plain',[],{}),('asan-ubsan',['-fsanitize=address,undefined','-fno-sanitize-recover=all'],{'ASAN_OPTIONS':'detect_leaks=0:halt_on_error=1','UBSAN_OPTIONS':'halt_on_error=1'})]
    if variant=='mobile-ios':modes.append(('tsan',['-fsanitize=thread'],{'TSAN_OPTIONS':'halt_on_error=1'}))
    for mode,san,env in modes:
     label=variant+'-'+mode;binary=out/label;command=['xcrun','clang++','-std=c++14','-O1','-g','-Wall','-Wextra','-Werror','-Wno-unused-function','-Wno-unused-variable','-pthread','-fno-omit-frame-pointer','-I',folder,FIXTURE,'-o',binary]+flags+san
     r=call(command,'build-'+label,30);r.update(kind='build',pass_=r['exit']==0 and not r['timeout']);r['pass']=r.pop('pass_');records.append(r)
     if not r['pass']:raise RuntimeError('Build failed '+label)
     for case in (['atomic-getter'] if mode=='tsan' else CASES):
      r=call([binary,case],label+'-'+case,15,env);r.update(kind='case',variant=variant,mode=mode,case=case,pass_=r['exit']==0 and not r['timeout'] and Path(r['stdout']).read_text().strip()=='PASS '+case);r['pass']=r.pop('pass_');records.append(r);print(label+' '+case+' '+str(r['pass']),flush=True)
      if not r['pass']:raise RuntimeError('First case failed '+label+' '+case)
    # Safe reconstructed control removes only both expiry call sites from exact
    # wait prelude, never executes the original unsafe timer/destructor.
    negative=folder/('negative-'+variant);negative.mkdir()
    for name in ['cursor-class.inc','cursor-methods.inc','cursor-preference.inc']:shutil.copy2(folder/name,negative/name)
    altered=loop.replace(expiry,'/* reconstructed negative: expiry call removed */');(negative/'cursor-loop.inc').write_text(altered)
    (negative/'removed-expiry.diff').write_text(''.join(difflib.unified_diff(loop.splitlines(True),altered.splitlines(True),fromfile='current exact wait span',tofile='reconstructed missing expiry calls')))
    binary=out/('negative-'+variant);r=call(['xcrun','clang++','-std=c++14','-O1','-g','-Wno-unused-function','-pthread','-I',negative,FIXTURE,'-o',binary]+flags,'build-negative-'+variant,30);r.update(kind='negative-build',pass_=r['exit']==0 and not r['timeout']);r['pass']=r.pop('pass_');records.append(r)
    if not r['pass']:raise RuntimeError('Negative build failed')
    for case in ['loop-idle','loop-filtered']:
     r=call([binary,case],'negative-'+variant+'-'+case);r.update(kind='reconstructed-negative',variant=variant,case=case,pass_=r['exit']==1 and not r['timeout'] and 'FAIL line=' in Path(r['stderr']).read_text());r['pass']=r.pop('pass_');records.append(r)
     if not r['pass']:raise RuntimeError('Negative failed to discriminate')
 except Exception as e:failure=repr(e)
 unchanged={p:{'before':h,'after':sha(Path(p)),'unchanged':h==sha(Path(p))}for p,h in pins.items()}
 passed=not failure and all(x['pass'] for x in records) and all(x['unchanged'] for x in unchanged.values())
 receipt={'status':'pass' if passed else 'fail','failure':failure,'sources':unchanged,'structuralChecks':checks,'extracted':extractions,'records':records,'limits':['Minimal test class uses exact production cursor field declarations and exact six methods; full EventThread/TU not compiled','Exact process wait span compiled; filters/control/settings handlers are explicit stubs; whole event dispatch not executed','SDL clock/events/showcursor stubs; native threads only for real atomic getter/store stress','Reconstructed missing-expiry control is safe and labelled, not original unsafe timer execution','Original control inspected structurally only; LeakSanitizer disabled; no app/game/SDL timer/sim/device/performance test']}
 (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print(out/'receipt.json');return 0 if passed else 1
if __name__=='__main__':raise SystemExit(main())
