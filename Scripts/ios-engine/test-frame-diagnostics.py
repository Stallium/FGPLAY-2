#!/usr/bin/env python3
from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[2]
source = r'''
#include "runtime_frame_diagnostics.h"
#include <cassert>
#include <cmath>
static bool near(double a,double b) { return std::abs(a-b)<0.00001; }
int main() {
 RuntimeFrameDiagnostics d;
 assert(d.summary(0).lastSwapAgeMS == -1);
 double now=0; d.update(now);
 for (int i=1; i<=100; ++i) { now+=i/1000.0; d.update(now); }
 auto s=d.summary(now);
 assert(s.updateEntries==101 && s.intervalSamples==100);
 assert(near(s.intervalP50MS,50) && near(s.intervalP95MS,95));
 assert(near(s.intervalP99MS,99) && near(s.intervalMaxMS,100));
 d.swap(now, 8, true); d.swap(now+0.2, 3, false);
 s=d.summary(now+0.5);
 assert(s.swapAttempts==2 && s.successfulSwaps==1);
 assert(near(s.lastSwapAgeMS,500) && near(s.swapP95MS,8));
 assert(d.shouldReport(now)); assert(!d.shouldReport(now+0.5));
 assert(d.shouldReport(now+0.6,true)); assert(!d.shouldReport(now+1));
 d.resetTiming(); now+=20; d.update(now);
 assert(d.summary(now).intervalSamples==0); // pause is not a gameplay hitch
 for(int i=0;i<150;++i) { now+=0.016; d.update(now); }
 s=d.summary(now); assert(s.intervalSamples==120);
 assert(near(s.intervalMaxMS,16) && s.successfulSwaps==1);
}
'''
with tempfile.TemporaryDirectory(prefix='rpgmr-frame-diagnostics-') as tmp:
 p=Path(tmp); (p/'test.cpp').write_text(source)
 subprocess.run(['xcrun','clang++','-std=c++14','-Wall','-Wextra','-Werror','-fsanitize=undefined','-I',str(root/'ThirdParty/mkxp-z-apple-mobile/src'),str(p/'test.cpp'),'-o',str(p/'test')],check=True)
 subprocess.run([str(p/'test')],check=True)
print('Frame diagnostics PASS: counters, failed swap, sample age, percentiles, ring wrap, pause reset, bounded reports.')
