#!/usr/bin/env python3
"""A/B the actual FPSLimiter and Graphics::update missed-frame branch.

SDL time and rendering are deterministic doubles. This proves no extra sleep,
no catch-up bursts, unchanged logical tick count; not a device FPS measurement.
"""
import argparse
import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location('clock_fixture', Path(__file__).with_name('test-frame-clock.py'))
CLOCK = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(CLOCK)
CASES = r'''
struct FixturePermit { void finish() {} };
#define IOS_CHECK_PAUSE() do {} while (0)
struct LateFrame {
 FPSLimiter fpsLimiter;
 bool useFrameSkip;
 unsigned ticks=0, submissions=0;
 explicit LateFrame(unsigned fps,bool skip):fpsLimiter(fps),useFrameSkip(skip) {}
 void finishSimulationTickWithoutSwap() { fpsLimiter.delay(); ++ticks; }
 void update(uint64_t renderTicks);
};
void LateFrame::update(uint64_t renderTicks) {
 auto *p=this; FixturePermit framePermit;
 FIXTURE_ACTUAL_LATE_BRANCH
 fixtureClock+=renderTicks;
 fpsLimiter.delay(); ++ticks; ++submissions;
}
int main() {
 // Fast-forward stalls belong to test-fast-forward-cadence.py.
 for(unsigned fps: {40u,50u,60u}) for(int scale: {1000})
 for(bool skip: {false,true}) for(uint64_t stallMS: {40u,80u,120u,1000u}) {
  fixtureClock=0; LateFrame frame(fps,skip);
  frame.fpsLimiter.setDesiredFPS(fps,scale); frame.fpsLimiter.rebase();
  const uint64_t render=1000000;
  frame.update(render);
  uint64_t first=fixtureClock;
  fixtureClock+=stallMS*1000000;
  const uint64_t entered=fixtureClock;
  const bool overdue=frame.fpsLimiter.frameSkipRequired();
  frame.update(render);
  const uint64_t recovered=fixtureClock;
  const uint64_t expectedWork=skip && overdue ? 0 : render;
  const uint64_t extra=recovered-entered-expectedWork;
  const uint64_t previous=fixtureClock;
  frame.update(render);
  const uint64_t nextInterval=fixtureClock-previous;
  if(frame.ticks!=3 || frame.submissions!=(skip && overdue ? 2u:3u)) return 4;
  if(overdue && nextInterval+1<frame.fpsLimiter.tpf) return 5;
  std::printf("{\"fps\":%u,\"scale\":%d,\"skip\":%d,\"stallMS\":%llu,\"overdue\":%d,\"extraWaitNS\":%llu,\"nextIntervalNS\":%llu,\"ticks\":%u,\"submissions\":%u}\n",
   fps,scale,skip,(unsigned long long)stallMS,overdue,(unsigned long long)extra,
   (unsigned long long)nextInterval,frame.ticks,frame.submissions);
 }
}
'''


def build(source,out,label):
 text=source.read_text()
 start=text.index('struct FPSLimiter {')
 limiter=text[start:text.index('\nstruct GraphicsPrivate',start)]
 start=text.index('    if (p->fpsLimiter.frameSkipRequired()) {',text.index('void Graphics::update('))
 branch=text[start:text.index('\n    p->checkResize();',start)]
 unit=out/(label+'.cpp')
 unit.write_text(CLOCK.PRELUDE+limiter+CASES.replace('FIXTURE_ACTUAL_LATE_BRANCH',branch))
 exe=out/label
 command=['xcrun','clang++','-std=c++14','-O2','-fsanitize=undefined','-fno-sanitize-recover=all','-I',str(source.parent.parent),'-I',str(CLOCK.DEFAULT.parent.parent),str(unit),'-o',str(exe)]
 subprocess.run(command,check=True,timeout=30)
 run=subprocess.run([str(exe)],check=True,capture_output=True,text=True,timeout=15)
 (out/(label+'.jsonl')).write_text(run.stdout)
 rows=[json.loads(line) for line in run.stdout.splitlines()]
 return {'source':str(source),'sha256':hashlib.sha256(source.read_bytes()).hexdigest(),'command':command,'cases':rows}


def main():
 ap=argparse.ArgumentParser(description=__doc__)
 ap.add_argument('--baseline-source',type=Path,required=True)
 ap.add_argument('--output',type=Path,required=True)
 args=ap.parse_args(); args.output.mkdir(parents=True,exist_ok=False)
 current=build(CLOCK.DEFAULT,args.output,'current')
 baseline=build(args.baseline_source,args.output,'baseline')
 fixes=[]
 for a,b in zip(current['cases'],baseline['cases']):
  for k in ('fps','scale','skip','stallMS','overdue','ticks','submissions'):
   assert a[k]==b[k], (k,a,b)
  if a['overdue']:
   assert a['extraWaitNS']==0,a
   if not a['skip']:
    assert b['extraWaitNS']>0,b
    fixes.append(b['extraWaitNS']/1000000.0)
  else:
   assert a==b,(a,b)
 receipt={'status':'PASS','caseCount':len(current['cases']),'fixedCases':len(fixes),'removedExtraWaitMS':{'min':min(fixes),'max':max(fixes)},'current':current,'baseline':baseline,'limits':'Actual extracted code, deterministic SDL/OS/render. Not device performance or game acceptance.'}
 (args.output/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
 print(json.dumps({k:v for k,v in receipt.items() if k not in ('current','baseline')}))

if __name__=='__main__': main()
