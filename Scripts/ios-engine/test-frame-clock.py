#!/usr/bin/env python3
"""Compile actual mobile FPSLimiter + Graphics constructor with a deterministic SDL clock.

Only clock/OS/renderer dependencies are adapted. No game, engine build, or device.
An optional checkpoint graphics.cpp supplies a negative control, never patched in place.
"""
import argparse
import hashlib
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
DEFAULT = ROOT / 'ThirdParty/mkxp-z-apple-mobile/src/display/graphics.cpp'

PRELUDE = r'''
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cerrno>
#include <ctime>
#include <iostream>
#include <stdexcept>
#include <string>
#include <cmath>
#include <vector>
#include "runtime_timescale.h"
#include "fast_forward_cadence.h"
static uint64_t fixtureClock = 0;
static const uint64_t fixtureFrequency = 1000000000;
typedef uint32_t Uint32;
static uint64_t SDL_GetPerformanceCounter() { return fixtureClock; }
// Display-link VSync grid (0 period = no recent display-link sample).
static uint64_t fixtureVsyncPhase = 0, fixtureVsyncPeriod = 0;
static int mkxp_getDisplayVSyncGrid(uint64_t *anchor, uint64_t *period) {
 if (!fixtureVsyncPeriod) return 0;
 uint64_t next = fixtureVsyncPhase;
 while (next <= fixtureClock) next += fixtureVsyncPeriod;  // CADisplayLink targetTimestamp
 *anchor = next; *period = fixtureVsyncPeriod; return 1;
}
static int fixtureQoSRequests = 0;
static int fixture_set_qos(int, int) { ++fixtureQoSRequests; return 0; }
static void fixture_mach_wait_until(uint64_t deadline) { if (fixtureClock < deadline) fixtureClock = deadline; }
#define pthread_set_qos_class_self_np fixture_set_qos
#define QOS_CLASS_USER_INTERACTIVE 0x21
#define mach_wait_until fixture_mach_wait_until
#define RPGMR_SPIN_PAUSE() (fixtureClock += 1)
static uint64_t SDL_GetPerformanceFrequency() { return fixtureFrequency; }
static void SDL_Delay(Uint32 ms) { fixtureClock += uint64_t(ms)*1000000; }
static int fixture_nanosleep(const timespec *req, timespec *) {
 fixtureClock += uint64_t(req->tv_sec)*1000000000 + uint64_t(req->tv_nsec); return 0;
}
#define nanosleep fixture_nanosleep
#define HAVE_NANOSLEEP 1
#define NS_PER_S 1000000000
template<class T> static T checkedNarrow(uint64_t x) { return static_cast<T>(x); }
struct FixtureDebug { template<class T> FixtureDebug &operator<<(const T &) { return *this; } };
static FixtureDebug Debug() { return {}; }
static bool mkxp_debugLogEnabled() { return false; }
static void mkxp_debugLog(const char *, const char *, const char *) {}
static int rgssVer=1;
'''

ADAPTER = r'''
struct FixtureConfig { bool syncToRefreshrate; int fixedFramerate; };
struct RGSSThreadData { FixtureConfig config; int refreshRate; };
struct GraphicsPrivate {
 int frameRate; FPSLimiter fpsLimiter;
 explicit GraphicsPrivate(RGSSThreadData *) : frameRate(DEF_FRAMERATE), fpsLimiter(frameRate) {}
};
struct Graphics {
 GraphicsPrivate *p;
 explicit Graphics(RGSSThreadData *);
 ~Graphics() { delete p; }
};
'''

CASES = r'''
static void require(bool ok, const char *message) { if (!ok) throw std::runtime_error(message); }
static void repeated(unsigned fps, int scale, unsigned count) {
 fixtureClock=0; FPSLimiter limiter(static_cast<uint16_t>(fps));
 limiter.setDesiredFPS(static_cast<uint16_t>(fps),scale); limiter.rebase();
 for (unsigned i=1; i<=count; ++i) {
  fixtureClock += 5000000; // 5 ms script/render work, then setter reasserted every tick
  limiter.setDesiredFPS(static_cast<uint16_t>(fps),scale);
  limiter.delay();
  const uint64_t expected = uint64_t(i)*fixtureFrequency*1000/(uint64_t(fps)*scale);
  if (fixtureClock!=expected) {
   std::cerr << "fps="<<fps<<" scale="<<scale<<" tick="<<i
             <<" observed_ns="<<fixtureClock<<" expected_ns="<<expected<<"\n";
   throw std::runtime_error("reasserting setter changed absolute cadence/fractional phase");
  }
 }
}
// Fast-forward: the first picture is immediate, then `scale` ticks per nominal
// frame for as long as it runs, whatever the setter reasserts.
static void repeatedTurbo(unsigned fps, int scale, unsigned count) {
 fixtureClock=0; FPSLimiter limiter(static_cast<uint16_t>(fps));
 limiter.setDesiredFPS(static_cast<uint16_t>(fps),scale); limiter.rebase();
 fixtureClock+=5000000; require(limiter.finishTick(),"first fast-forward tick not shown"); limiter.delay();
 const uint64_t start=fixtureClock; require(start==5000000,"first fast-forward tick waited");
 unsigned shown=0;
 for (unsigned i=1; i<=count; ++i) {
  fixtureClock += 3000000;
  limiter.setDesiredFPS(static_cast<uint16_t>(fps),scale);
  shown += limiter.finishTick() ? 1 : 0; limiter.delay();
 }
 const double nominal=double(fixtureFrequency)/fps;
 const double expected=double(count)*nominal*1000/scale;
 require(std::fabs(double(fixtureClock-start)-expected)<nominal,"fast-forward speed drifted");
 require(std::abs(int(shown)-int(count*1000/scale))<=1,"wrong number of pictures without display information");
}
static uint64_t ctorPeriod(int refresh, int fixed, bool sync, int version=1) {
 fixtureClock=0; rgssVer=version;
 RGSSThreadData data{{sync,fixed},refresh}; Graphics graphics(&data);
 fixtureClock += 5000000; graphics.p->fpsLimiter.delay();
 const uint64_t first=fixtureClock;
 fixtureClock += 5000000; graphics.p->fpsLimiter.delay();
 return fixtureClock-first; // startup phase may reset once; steady interval must match logical target
}
// Runs `ticks` presented frames at normal speed against a display grid and
// returns every wake time (the moment the frame starts rendering).
static std::vector<uint64_t> gridRun(unsigned fps, uint64_t period, uint64_t phase, unsigned ticks, int scale=1000, std::vector<uint64_t> *pictures=nullptr) {
 fixtureClock=0; fixtureVsyncPeriod=period; fixtureVsyncPhase=phase;
 FPSLimiter limiter(static_cast<uint16_t>(fps)); limiter.setDesiredFPS(static_cast<uint16_t>(fps),scale); limiter.rebase();
 std::vector<uint64_t> wakes;
 for (unsigned i=0; i<ticks; ++i) { fixtureClock += 4000000; const bool shown=limiter.finishTick(); limiter.delay(); wakes.push_back(fixtureClock); if (shown && pictures) pictures->push_back(fixtureClock); }
 fixtureVsyncPeriod=0; return wakes;
}
static uint64_t guardFor(uint64_t period) { return std::min<uint64_t>(period/6, 2000000); }
static void requireOnGrid(const std::vector<uint64_t> &wakes, uint64_t period, uint64_t phase, size_t from) {
 for (size_t i=from; i<wakes.size(); ++i)
  require((wakes[i]-phase)%period==guardFor(period),"wake not phase-locked just after a VSync");
}
int main(int argc,char **argv) {
 try {
  if (argc!=2) return 2;
  const std::string mode=argv[1];
  if (mode=="ios_policy") {
   require(!RuntimePresentationPacingPolicy::externalVSyncAvailable,"iOS build must not trust eglSwapInterval");
   for (int scale : {1000,1250,1500,2000}) for (bool sync : {false,true}) for (bool matches : {false,true})
    require(RuntimePresentationPacingPolicy::requiredSwapInterval(scale,sync,matches)==0,"iOS requested external VSync");
   std::cout << "PASS " << mode << "\n"; return 0;
  }
  if (mode=="qos") {
   fixtureClock=0; fixtureQoSRequests=0; FPSLimiter limiter(40);
   for (int i=0;i<5;++i) { fixtureClock+=1000000; limiter.delay(); }
   require(fixtureQoSRequests==1,"interactive QoS not requested exactly once");
   std::cout << "PASS " << mode << "\n"; return 0;
  }
  if (mode=="vsync40on120") {
   const uint64_t period=8333333, phase=3100000;
   const auto wakes=gridRun(40,period,phase,1200);
   requireOnGrid(wakes,period,phase,1);
   for (size_t i=2;i<wakes.size();++i) require(wakes[i]-wakes[i-1]==3*period,"40 FPS on 120 Hz is not exactly three VSyncs per frame");
   const double mean=(double)(wakes.back()-wakes[1])/(double)(wakes.size()-2);
   require(std::fabs(mean-25000000.0)<1000.0,"logical 40 FPS cadence changed");
  }
  else if (mode=="vsync60on60") {
   const uint64_t period=16666667, phase=700000;
   const auto wakes=gridRun(60,period,phase,900);
   requireOnGrid(wakes,period,phase,1);
   for (size_t i=2;i<wakes.size();++i) require(wakes[i]-wakes[i-1]==period,"60 FPS on 60 Hz skipped or doubled a VSync");
  }
  else if (mode=="vsync40on60") {
   const uint64_t period=16666667, phase=5000000;
   const auto wakes=gridRun(40,period,phase,1200);
   requireOnGrid(wakes,period,phase,1);
   unsigned twos=0, ones=0;
   for (size_t i=2;i<wakes.size();++i) {
    const uint64_t d=wakes[i]-wakes[i-1];
    require(d==period||d==2*period,"40 FPS on 60 Hz left the 1/2 VSync pattern");
    if (d==period) { ++ones; require(i<3 || wakes[i-1]-wakes[i-2]==2*period,"two consecutive single-VSync frames (burst)"); }
    else ++twos;
   }
   require(ones>0 && twos>0 && (twos>=ones*0.9 && twos<=ones*1.1),"40 FPS on 60 Hz is not a deterministic 2-1 pattern");
   const double mean=(double)(wakes.back()-wakes[1])/(double)(wakes.size()-2);
   require(std::fabs(mean-25000000.0)<20000.0,"logical 40 FPS cadence changed on 60 Hz");
  }
  else if (mode=="vsync_slow_link") {
   // The link reports 30 Hz while the game runs at 40: the grid cannot carry
   // one frame per VSync, so the rational clock must stay in charge.
   const auto wakes=gridRun(40,33333333,1000000,400);
   for (size_t i=2;i<wakes.size();++i) require(wakes[i]-wakes[i-1]==25000000,"slow link slowed the game");
  }
  else if (mode=="vsync_turbo") {
   const uint64_t period=8333333, phase=3100000;
   std::vector<uint64_t> pictures;
   const auto wakes=gridRun(40,period,phase,400,2000,&pictures);
   requireOnGrid(pictures,period,phase,1);
   for (size_t i=2;i<pictures.size();++i) require(pictures[i]-pictures[i-1]==3*period,"x2 pictures are not three VSyncs apart");
   for (size_t i=4;i<wakes.size();++i) require(std::llabs((long long)(wakes[i]-wakes[i-1])-12500000)<=2,"x2 ticks are not evenly spaced between pictures");
  }
  else if (mode=="vsync_late_frame") {
   // A 40 ms script spike must not cause two presents inside one VSync slot.
   const uint64_t period=8333333, phase=0;
   fixtureClock=0; fixtureVsyncPeriod=period; fixtureVsyncPhase=phase;
   FPSLimiter limiter(40); limiter.rebase();
   std::vector<uint64_t> wakes;
   for (unsigned i=0;i<200;++i) { fixtureClock += (i==50?40000000:4000000); limiter.delay(); wakes.push_back(fixtureClock); }
   fixtureVsyncPeriod=0;
   for (size_t i=2;i<wakes.size();++i)
    require((wakes[i]-phase)/period != (wakes[i-1]-phase)/period,"two frames submitted inside one VSync slot");
   for (size_t i=60;i<wakes.size();++i) require(wakes[i]-wakes[i-1]==3*period,"cadence did not recover after a spike");
  }
  else if (mode=="vsync_reset_after_stall") {
   // Essentials calls Graphics.frame_reset after every tilemap repaint, often
   // right after a long script frame. The reset forgives the debt: the late
   // frame goes out at the next VSync instead of waiting one more period.
   const uint64_t period=8333333, phase=0;
   fixtureClock=0; fixtureVsyncPeriod=period; fixtureVsyncPhase=phase;
   FPSLimiter limiter(40); limiter.rebase();
   std::vector<uint64_t> wakes;
   for (unsigned i=0;i<120;++i) {
    fixtureClock += (i==50?40000000:4000000);
    const uint64_t entry=fixtureClock;
    if (i==50) limiter.resetFrameAdjust();
    limiter.delay(); wakes.push_back(fixtureClock);
    if (i==50) require(fixtureClock-entry<=period+guardFor(period),"reset after a late frame added a whole period");
   }
   fixtureVsyncPeriod=0;
   for (size_t i=2;i<wakes.size();++i)
    require((wakes[i]-phase)/period != (wakes[i-1]-phase)/period,"two frames submitted inside one VSync slot");
   for (size_t i=56;i<wakes.size();++i) require(wakes[i]-wakes[i-1]==3*period,"cadence did not recover after a reset");
  }
  else if (mode=="reset_on_time") {
   // A reset on a frame that is on time keeps the logical cadence.
   fixtureClock=0; FPSLimiter limiter(40); limiter.rebase();
   for (unsigned i=1;i<=20;++i) { fixtureClock+=5000000; if (i==10) limiter.resetFrameAdjust(); limiter.delay();
    require(fixtureClock==uint64_t(i)*25000000,"reset on an on-time frame moved the cadence"); }
  }
  else if (mode=="reset_turbo") {
   fixtureClock=0; FPSLimiter limiter(40); limiter.setDesiredFPS(40,2000); limiter.rebase();
   for (unsigned i=0;i<10;++i) { fixtureClock+=2000000; limiter.finishTick(); limiter.delay(); }
   fixtureClock+=30000000; const uint64_t entry=fixtureClock; limiter.resetFrameAdjust();
   require(limiter.finishTick(),"x2 late tick not shown"); limiter.delay();
   require(fixtureClock==entry,"x2 reset after a stall slept");
   uint64_t last=fixtureClock;
   for (unsigned i=0;i<8;++i) { fixtureClock+=2000000; if (limiter.finishTick()) { limiter.delay();
     require(fixtureClock-last==25000000,"x2 cadence lost after a reset"); last=fixtureClock; } else limiter.delay(); }
   // Back to normal speed: the next frame is one nominal frame later.
   limiter.setDesiredFPS(40,1000); const uint64_t before=fixtureClock; fixtureClock+=2000000;
   require(limiter.finishTick(),"x1 tick not shown"); limiter.delay();
   require(fixtureClock-before==25000000,"x1 did not resume one frame after fast-forward");
  }
  else if (mode=="reset_resume") {
   fixtureClock=0; FPSLimiter limiter(40); limiter.rebase();
   for (unsigned i=0;i<10;++i) { fixtureClock+=5000000; limiter.delay(); }
   fixtureClock+=5000000000ull; const uint64_t entry=fixtureClock; limiter.resetFrameAdjust(); limiter.delay();
   require(fixtureClock==entry,"resume after a pause waited");
   const uint64_t after=fixtureClock; fixtureClock+=5000000; limiter.delay();
   require(fixtureClock-after==25000000,"cadence after resume");
  }
  else if (mode=="setter40") repeated(40,1000,240);
  else if (mode=="setter50") repeated(50,1000,250);
  else if (mode=="turbo50") { repeatedTurbo(50,1250,500); repeatedTurbo(40,2000,500); repeatedTurbo(40,3000,600); repeatedTurbo(60,4000,800); }
  else if (mode=="fraction59") repeated(59,1000,500);
  else if (mode=="normalized") {
   fixtureClock=0; FPSLimiter limiter(0); const uint64_t deadline=limiter.schedule.nextDeadline;
   fixtureClock+=5000000; limiter.setDesiredFPS(1);
   require(!limiter.schedule.resetFlag && limiter.schedule.nextDeadline==deadline,"0->1 normalization reset clock");
  }
  else if (mode=="rate_change") {
   fixtureClock=0; FPSLimiter limiter(40); fixtureClock+=5000000; limiter.delay();
   require(fixtureClock==25000000,"initial40 cadence");
   limiter.setDesiredFPS(50); require(limiter.schedule.resetFlag,"changed target did not reset phase");
   limiter.rebase(); fixtureClock+=5000000; limiter.delay();
   require(fixtureClock==45000000,"changed50 not applied");
   limiter.setDesiredFPS(50,2000); limiter.rebase(); fixtureClock+=5000000; limiter.finishTick(); limiter.delay();
   fixtureClock+=5000000; limiter.finishTick(); limiter.delay();
   require(fixtureClock==60000000,"changed x2 not applied");
  }
  else if (mode=="ctor_default") {
   for (int refresh: {60,120}) for (bool sync: {false,true})
    require(ctorPeriod(refresh,0,sync)==25000000,"XP default clock replaced by refresh");
   require(ctorPeriod(120,0,true,3)>=16666666 && ctorPeriod(120,0,true,3)<=16666667,"RGSS3 default60 changed");
  }
  else if (mode=="ctor_fixed") {
   for (int refresh: {60,120}) for (bool sync: {false,true}) {
    require(ctorPeriod(refresh,40,sync)==25000000,"fixed40 ignored under vsync");
    require(ctorPeriod(refresh,50,sync)==20000000,"fixed50 ignored under vsync");
   }
  }
  else if (mode=="ctor_unlimited") {
   for (bool sync: {false,true}) {
    fixtureClock=0;rgssVer=1;RGSSThreadData data{{sync,-1},120};Graphics graphics(&data);
    require(graphics.p->fpsLimiter.disabled,"explicit negative fixed target not disabled");
    fixtureClock+=5000000;graphics.p->fpsLimiter.delay();require(fixtureClock==5000000,"disabled clock slept");
   }
  }
  else if (mode=="single_owner_policy") {
   for (unsigned fps : {40u,50u,60u}) for (int refresh : {60,120})
    for (bool sync : {false,true}) for (int scale : {1000,1250,1500,2000}) {
     const bool matches = fps==static_cast<unsigned>(refresh);
     const int expected = scale==1000 && sync && matches ? 1 : 0;
     const int required = RuntimePresentationPacingPolicy::requiredSwapInterval(scale,sync,matches);
     require(required==expected,"wrong clock request for frame/display matrix");
     for (int applied : {-1,0,1}) {
      require(RuntimePresentationPacingPolicy::usesExternalVSync(scale,sync,matches,applied)==
              (expected==1 && applied==1),"VSync admission inconsistent with applied clock");
      require(RuntimePresentationPacingPolicy::hasSingleWaitOwner(required,applied)==
              (applied==0 || (expected==1 && applied==1)),"accepted two wait owners or unknown interval");
     }
   }
   require(RuntimePresentationPacingPolicy::hasSingleWaitOwner(1,0),"failed VSync enable cannot use software fallback");
   require(!RuntimePresentationPacingPolicy::hasSingleWaitOwner(0,1),"failed VSync disable accepted double pacing");
  }
  else return 2;
  std::cout << "PASS " << mode << "\n"; return 0;
 } catch (const std::exception &e) { std::cerr << "FAIL " << e.what() << "\n";return 1; }
}
'''


def compile_source(source, directory, label, defines=()):
    original = source.read_bytes()
    text = original.decode()
    start = text.index('struct FPSLimiter {')
    limiter = text[start:text.index('\nstruct GraphicsPrivate', start)]
    start = text.index('Graphics::Graphics(RGSSThreadData *data) {')
    constructor = text[start:text.index('\nGraphics::~Graphics', start)]
    default = re.search(r'^#define DEF_FRAMERATE .+$', text, re.M).group()
    # Adapter initialization matches the actual GraphicsPrivate initializer, not a reimplemented policy.
    if 'frameRate(DEF_FRAMERATE)' not in text or 'fpsLimiter(frameRate)' not in text:
        raise RuntimeError('Actual initializer changed; adapter needs review')
    generated = directory / (label + '.cpp')
    generated.write_text(PRELUDE + default + '\n' + limiter + ADAPTER + constructor + CASES)
    executable = directory / label
    header_root = source.parent.parent
    subprocess.run(['xcrun','clang++','-std=c++14','-Wall','-Wextra','-Werror',
                    '-fsanitize=undefined','-fno-sanitize-recover=all','-I',str(header_root),
                    *['-D'+define for define in defines],
                    str(generated),'-o',str(executable)],check=True,timeout=30)
    if source.read_bytes() != original:
        raise RuntimeError('Source changed during validation')
    print(label+' sourceSHA256='+hashlib.sha256(original).hexdigest(),flush=True)
    return executable


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source',type=Path,default=DEFAULT)
    parser.add_argument('--baseline-source',type=Path)
    args=parser.parse_args()
    with tempfile.TemporaryDirectory(prefix='rpgmr-frame-clock-') as tmp:
        directory=Path(tmp)
        executable=compile_source(args.source,directory,'current')
        for case in ['setter40','setter50','turbo50','fraction59','normalized','rate_change','ctor_default','ctor_fixed','ctor_unlimited','single_owner_policy',
                     'qos','vsync40on120','vsync60on60','vsync40on60','vsync_slow_link','vsync_turbo','vsync_late_frame',
                     'vsync_reset_after_stall','reset_on_time','reset_turbo','reset_resume']:
            subprocess.run([str(executable),case],check=True,timeout=5)
        ios_policy=compile_source(args.source,directory,'ios_policy',('RPGMR_EXTERNAL_VSYNC_AVAILABLE=0',))
        subprocess.run([str(ios_policy),'ios_policy'],check=True,timeout=5)
        if args.baseline_source:
            baseline=compile_source(args.baseline_source,directory,'baseline')
            for case in ['setter40','setter50','turbo50','fraction59','ctor_default','ctor_fixed','ctor_unlimited']:
                result=subprocess.run([str(baseline),case],timeout=5)
                if result.returncode!=1:
                    raise RuntimeError('Negative control did not fail expected assertion: '+case)
                print('EXPECTED baseline failure '+case,flush=True)
    print('Real frame-clock fixture PASS; fake SDL clock/OS timing and minimal renderer adapter, not a performance/device benchmark.')


if __name__=='__main__':
    main()
