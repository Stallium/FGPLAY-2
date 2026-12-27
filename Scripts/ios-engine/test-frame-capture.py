#!/usr/bin/env python3
"""Actual header tests: bounded capture and wall-clock phases; no engine/device/benchmark."""
import argparse
import datetime
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
HEADER = ROOT / 'ThirdParty/mkxp-z-apple-mobile/src/runtime_frame_diagnostics.h'
SOURCE = r'''
#include "runtime_frame_diagnostics.h"
#include <cassert>
#include <limits>
#include <cmath>
#include <cstring>
#include <cstdio>
#include <cstdlib>
#include <new>
static std::size_t allocations=0;
void *operator new(std::size_t n) { ++allocations; if(void *p=std::malloc(n?n:1)) return p; throw std::bad_alloc(); }
void *operator new[](std::size_t n) { return ::operator new(n); }
void operator delete(void *p) noexcept { std::free(p); }
void operator delete[](void *p) noexcept { std::free(p); }
void operator delete(void *p,std::size_t) noexcept { std::free(p); }
void operator delete[](void *p,std::size_t) noexcept { std::free(p); }
static void closeEnough(double got,double want) { assert(std::fabs(got-want)<0.000001); }
static void submit(RuntimeFrameDiagnostics &d, double now, unsigned fps=40,
                   int scale=1000, bool success=true) {
 d.swap(now, 0.25, success);
 d.captureSwap(now, 0.25, fps, scale, success);
}
static void baseline() {
 RuntimeFrameDiagnostics normal;
 assert(normal.capturedSwaps().capacity()==0);
 for(int i=0;i<1000;++i) submit(normal,i*0.025);
 assert(normal.capturedSwaps().empty() && normal.capturedSwaps().capacity()==0);
 assert(!normal.captureWasTruncated()); // ordinary path has no capture allocation
 normal.enableCapture(0); submit(normal,25);
 assert(normal.capturedSwaps().empty() && normal.capturedSwaps().capacity()==0);

 RuntimeFrameDiagnostics d; d.enableCapture(5);
 const auto capacity=d.capturedSwaps().capacity();
 submit(d,1); submit(d,1.025,40,1000,false);
 d.resetTiming(); submit(d,20); // pause creates an epoch without changing counters
 submit(d,20.02,50); submit(d,20.036,50,1250);
 const auto &v=d.capturedSwaps(); assert(v.size()==5 && v.capacity()==capacity);
 assert(!d.captureWasTruncated()); // exactly full has not dropped an event yet
 assert(v[0].sequence==1 && v[1].sequence==2 && !v[1].succeeded);
 assert(v[0].segment==v[1].segment && v[2].segment>v[1].segment);
 assert(v[3].segment>v[2].segment && v[4].segment>v[3].segment);
 assert(v[2].monotonicSeconds==20 && v[3].targetFPS==50 && v[4].milliscale==1250);
 assert(v[1].durationMS==0.25 && v[4].sequence==5);
 submit(d,20.052,50,1250);
 assert(v.size()==5 && v.capacity()==capacity && d.captureWasTruncated());
 assert(v.front().sequence==1 && v.back().sequence==5); // retains first N, not a ring
 auto s=d.summary(21); assert(s.swapAttempts==6 && s.successfulSwaps==5);

 RuntimeFrameDiagnostics bounded; bounded.enableCapture(std::numeric_limits<std::size_t>::max());
 const auto reserved=bounded.capturedSwaps().capacity();
 for(unsigned i=0;i<24001;++i) submit(bounded,i*0.025);
 assert(bounded.capturedSwaps().size()==24000 && bounded.captureWasTruncated());
 assert(bounded.capturedSwaps().capacity()==reserved); // no growing buffer during capture
 assert(bounded.capturedSwaps().back().sequence==24000);
}

static void begin(RuntimeFrameDiagnostics &d,double now) {
 d.beginGraphicsUpdate(now); d.update(now); // actual Graphics::update ordering
}
static void phasedSwap(RuntimeFrameDiagnostics &d,double now,double duration,
                       bool ok=true,double limiter=8,double gate=3) {
 d.swap(now,duration,ok);
 d.captureSwap(now,duration,40,1000,ok,limiter,gate,120,1,false);
}
static void noAssociation(const RuntimeFrameDiagnostics::CapturedSwap &v) {
 std::fprintf(stderr,"association update=%llu total=%.6f tail=%.6f outside=%.6f before=%.6f\n",
              static_cast<unsigned long long>(v.updateSequence),v.updateTotalMS,
              v.updateTailMS,v.outsideUpdateMS,v.updateBeforePacingMS);
 assert(v.updateTotalMS==-1 && v.updateTailMS==-1);
 assert(v.updateSequence==0);
 assert(v.outsideUpdateMS==-1 && v.updateBeforePacingMS==-1);
}
static void decomposition() {
 RuntimeFrameDiagnostics d;d.enableCapture(10);
 begin(d,1);d.beginRender(1.002);d.beginPacing(1.009);
 phasedSwap(d,1.024,4);d.endGraphicsUpdate(1.028);
 const auto &v=d.capturedSwaps()[0];
 assert(v.updateSequence==1 && v.outsideUpdateMS==-1);
 closeEnough(v.updateBeforePacingMS,9);closeEnough(v.renderBeforePacingMS,7);
 closeEnough(v.updateTotalMS,28);closeEnough(v.updateTailMS,4);
 closeEnough(v.updateBeforePacingMS+v.limiterWaitMS+v.presentationGateMS+
             v.durationMS+v.updateTailMS,v.updateTotalMS);
 assert(v.reportedRefreshRate==120 && v.appliedSwapInterval==1 && !v.externallyPaced);
 begin(d,1.035);d.beginRender(1.036);d.beginPacing(1.039);
 phasedSwap(d,1.050,4,true,5,2);d.endGraphicsUpdate(1.054);
 const auto &next=d.capturedSwaps()[1];assert(next.updateSequence==2);
 closeEnough(next.outsideUpdateMS,7);closeEnough(next.updateTotalMS,19);
 closeEnough(next.outsideUpdateMS+next.updateTotalMS,26);
}
static void multiple() {
 RuntimeFrameDiagnostics d;d.enableCapture(5);begin(d,2);
 d.beginRender(2.002);d.beginPacing(2.004);phasedSwap(d,2.012,3,true,4,1);
 d.beginRender(2.014);d.beginPacing(2.015);phasedSwap(d,2.026,4,true,5,2);
 d.endGraphicsUpdate(2.029);assert(d.capturedSwaps().size()==2);
 for(const auto &v:d.capturedSwaps()) noAssociation(v);
}
static void standalone() {
 RuntimeFrameDiagnostics d;d.enableCapture(2);
 d.beginRender(3);d.beginPacing(3.007);phasedSwap(d,3.022,4,true,8,3);
 d.endGraphicsUpdate(3.025);const auto &v=d.capturedSwaps()[0];
 noAssociation(v);closeEnough(v.renderBeforePacingMS,7);
 assert(v.limiterWaitMS==8 && v.presentationGateMS==3);
}
static void pauseReset() {
 RuntimeFrameDiagnostics d;d.enableCapture(5);begin(d,1);
 d.beginRender(1.005);d.beginPacing(1.007);phasedSwap(d,1.018,4,true,5,2);
 d.resetTiming();d.endGraphicsUpdate(100); // reset while RAII scope still lives
 assert(d.capturedSwaps()[0].updateTotalMS==-1);
 begin(d,200);d.beginRender(200.002);d.beginPacing(200.005);
 phasedSwap(d,200.016,4,true,5,2);d.endGraphicsUpdate(200.020);
 const auto &v=d.capturedSwaps()[1];assert(v.outsideUpdateMS==-1);
 closeEnough(v.updateTotalMS,20);assert(v.segment>d.capturedSwaps()[0].segment);
 assert(d.summary(201).intervalSamples==0); // 199-second pause is not a hitch sample
}
static void resetStandalone() {
 RuntimeFrameDiagnostics d;d.enableCapture(5);begin(d,7);
 d.beginRender(7.002);d.beginPacing(7.005);phasedSwap(d,7.016,4,true,5,2);
 d.resetTiming();d.endGraphicsUpdate(100);
 d.beginRender(101);d.beginPacing(101.007);phasedSwap(d,101.022,4,true,8,3);
 d.endGraphicsUpdate(101.025);
 noAssociation(d.capturedSwaps()[1]);
 closeEnough(d.capturedSwaps()[1].renderBeforePacingMS,7);
 // A reset before the first swap also invalidates that enclosing scope.
 begin(d,102);d.resetTiming();
 d.beginRender(103);d.beginPacing(103.007);phasedSwap(d,103.022,4,true,8,3);
 d.endGraphicsUpdate(103.025);noAssociation(d.capturedSwaps()[2]);
 assert(d.summary(104).intervalSamples==0);
}
static void cutoffRegular() {
 RuntimeFrameDiagnostics d;d.enableCapture(1);begin(d,4);
 d.beginRender(4.002);d.beginPacing(4.009);phasedSwap(d,4.024,4);
 assert(!d.isCapturing());assert(d.capturedSwaps()[0].updateTotalMS==-1);
 d.endGraphicsUpdate(4.028); // previously enabled RAII must finish last retained row
 closeEnough(d.capturedSwaps()[0].updateTotalMS,28);
 closeEnough(d.capturedSwaps()[0].updateTailMS,4);
 submit(d,5);assert(d.captureWasTruncated());
 closeEnough(d.capturedSwaps()[0].updateTotalMS,28);
}
static void cutoffMultiple() {
 RuntimeFrameDiagnostics d;d.enableCapture(1);begin(d,4);
 d.beginRender(4.002);d.beginPacing(4.004);phasedSwap(d,4.012,3,true,4,1);
 // Actual producer stops beginRender/beginPacing once isCapturing becomes false.
 phasedSwap(d,4.026,4,true,5,2);d.endGraphicsUpdate(4.029);
 assert(d.capturedSwaps().size()==1 && d.captureWasTruncated());
 noAssociation(d.capturedSwaps()[0]);
}
static void failedSwap() {
 RuntimeFrameDiagnostics d;d.enableCapture(2);begin(d,6);
 d.beginRender(6.002);d.beginPacing(6.009);phasedSwap(d,6.024,4,false);
 d.endGraphicsUpdate(6.028);const auto &v=d.capturedSwaps()[0];
 assert(!v.succeeded && v.updateSequence==1);closeEnough(v.updateTotalMS,28);
 const auto s=d.summary(7);assert(s.swapAttempts==1 && s.successfulSwaps==0 && s.lastSwapAgeMS==-1);
}
static void omittedPresentationPhases() {
 RuntimeFrameDiagnostics d;d.configureAutomaticCapture(true);
 d.context(40,2000,120,false,2,1);
 begin(d,1);d.beginRender(1.002);d.captureWithoutSwap(1.009,1.003,0);d.endGraphicsUpdate(1.010);
 // The post-startup gap opens an episode containing an actual no-swap tick.
 begin(d,3.1);d.beginRender(3.102);d.captureWithoutSwap(3.112,3.103,0);
 d.activity(4,1,2,1);d.endGraphicsUpdate(3.113);
 assert(d.incidents.size()==1);
 const auto &v=d.incidents.capturedEpisodes()[0].frames.back();
 assert(v.flags==RuntimeIncidentRecorder::NoPresentation);
 closeEnough(v.updateBeforePacingMS,3);closeEnough(v.renderMS,1);
 closeEnough(v.limiterMS,9);closeEnough(v.updateMS,13);
 assert(v.swapMS==-1 && v.gateMS==-1 && v.tailMS==-1 && v.swapInterval==0);
 assert(v.targetFPS==40 && v.scale==2000 && v.refresh==120);
 assert(v.thermal==2 && v.lowPower==1 && v.resourceCount==1 && v.gcCount==1);
 assert(v.resourceMS==4 && v.gcMS==2);
 auto s=d.summary(3.113);assert(s.swapAttempts==0 && s.successfulSwaps==0);
 d.markTransition();d.context(40,2000,120,true,2,1);
 begin(d,3.2);d.captureWithoutSwap(3.210,3.204,0);d.endGraphicsUpdate(3.211);
 const auto flags=d.incidents.capturedEpisodes()[0].frames.back().flags;
 assert(flags==(RuntimeIncidentRecorder::NoPresentation|RuntimeIncidentRecorder::Transition|RuntimeIncidentRecorder::Keyboard));
}
static void noAllocation() {
 RuntimeFrameDiagnostics d;const auto before=allocations;
 assert(!d.isCapturing());
 for(int i=0;i<1000;++i) {
  const double t=i*0.025;assert(!d.isCapturing());
  // More calls than normal production's disabled opt-in path: header itself must not allocate.
  begin(d,t);d.beginRender(t+.002);d.beginPacing(t+.009);
  phasedSwap(d,t+.024,4);d.endGraphicsUpdate(t+.028);
 }
 d.resetTiming();d.enableCapture(0);
 assert(allocations==before && d.capturedSwaps().capacity()==0 && d.capturedSwaps().empty());
 std::printf("default isCapturing=%d captured_size=%zu capacity=%zu new_allocations=%zu\n",
             d.isCapturing()?1:0,d.capturedSwaps().size(),d.capturedSwaps().capacity(),allocations-before);
}

static void gcCPUCoverage() {
 struct Coverage {double wall,cpu,want;unsigned gc,samples;};
 const Coverage cases[]={{80,4,4,1,1},{80,4,-1,2,1},{80,-1,-1,1,0},{0,-1,0,0,0}};
 for(const auto &c:cases) {
  RuntimeFrameDiagnostics d;d.enableCapture(4);d.configureAutomaticCapture(true);
  d.context(40,1000,120,false,0,0);
  begin(d,1);d.beginRender(1.002);d.beginPacing(1.003);phasedSwap(d,1.024,4);d.endGraphicsUpdate(1.026);
  begin(d,3.1);d.beginRender(3.102);d.beginPacing(3.103);phasedSwap(d,3.124,4);
  d.activity(2,1,c.wall,c.gc,c.cpu,c.samples);d.endGraphicsUpdate(3.126);
  assert(d.incidents.size()==1);
  const auto &incident=d.incidents.capturedEpisodes()[0].frames.back();
  closeEnough(incident.gcMS,c.wall);closeEnough(incident.gcCPUMS,c.want);
  assert(incident.gcCount==c.gc && incident.gcCPUSamples==c.samples);
  const auto &captured=d.capturedSwaps().back();
  closeEnough(captured.gcWallMS,c.wall);closeEnough(captured.gcCPUMS,c.want);
  assert(captured.gcCount==c.gc && captured.gcCPUSamples==c.samples);
  // An update with no collections must not inherit prior wall/CPU/coverage.
  begin(d,3.13);d.beginRender(3.131);d.beginPacing(3.132);phasedSwap(d,3.15,4);
  d.activity(0,0,0,0);d.endGraphicsUpdate(3.151);
  const auto &next=d.capturedSwaps().back();
  assert(next.gcWallMS==0 && next.gcCPUMS==0 && next.gcCount==0 && next.gcCPUSamples==0);
 }
}

int main(int argc,char **argv) {
 assert(argc==2);
 struct Case {const char *name;void(*fn)();};
 const Case cases[]={{"baseline",baseline},{"decomposition",decomposition},
 {"multiple-swaps",multiple},{"standalone-transition",standalone},
 {"pause-reset",pauseReset},{"reset-standalone",resetStandalone},{"cutoff-regular",cutoffRegular},
 {"cutoff-multiple-swaps",cutoffMultiple},{"failed-swap",failedSwap},
 {"no-allocation",noAllocation},{"omitted-presentation-phases",omittedPresentationPhases},{"gc-cpu-coverage",gcCPUCoverage}};
 for(const auto &c:cases) if(!std::strcmp(argv[1],c.name)) {
  c.fn();std::printf("PASS %s\n",c.name);return 0;
 }
 return 2;
}
'''

CASES = ['baseline', 'decomposition', 'multiple-swaps', 'standalone-transition',
         'pause-reset', 'reset-standalone', 'cutoff-regular', 'cutoff-multiple-swaps', 'failed-swap', 'no-allocation', 'omitted-presentation-phases', 'gc-cpu-coverage']

def run(output, header=HEADER, cases=CASES):
    output.mkdir(parents=True, exist_ok=False)
    before = header.read_bytes()
    source = output / 'test.cpp'
    source.write_text(SOURCE)
    results = []
    for name, flags in [('plain', []), ('asan-ubsan', ['-fsanitize=address,undefined',
                        '-fno-sanitize-recover=all', '-fno-omit-frame-pointer'])]:
        binary = output / ('test-' + name)
        command = ['xcrun', 'clang++', '-std=c++14', '-Wall', '-Wextra', '-Werror',
                   *flags, '-I', str(header.parent), str(source), '-o', str(binary)]
        built = subprocess.run(command, text=True, capture_output=True, timeout=30)
        (output / (name + '-build.stdout')).write_text(built.stdout)
        (output / (name + '-build.stderr')).write_text(built.stderr)
        results.append({'kind': 'compile', 'variant': name, 'command': command,
                        'exitCode': built.returncode})
        if built.returncode:
            continue
        for case in cases:
            executed = subprocess.run([str(binary), case], text=True,
                                      capture_output=True, timeout=10)
            stem = name + '-' + case
            (output / (stem + '.stdout')).write_text(executed.stdout)
            (output / (stem + '.stderr')).write_text(executed.stderr)
            results.append({'kind': 'case', 'variant': name, 'case': case,
                            'exitCode': executed.returncode, 'stdout': stem + '.stdout',
                            'stderr': stem + '.stderr'})
    stable = header.read_bytes() == before
    receipt = {'timeUTC': datetime.datetime.now(datetime.timezone.utc).isoformat(),
               'sourceHeader': str(header), 'sourceSHA256': hashlib.sha256(before).hexdigest(),
               'sourceStable': stable, 'fixtureSHA256': hashlib.sha256(SOURCE.encode()).hexdigest(),
               'wallClockOnly': True, 'cpuTelemetryFieldsFunctionallyTested': 'gc-cpu-coverage' in cases, 'actualCPUClockMeasured': False, 'engineOrDeviceExecuted': False, 'results': results}
    (output / 'receipt.json').write_text(json.dumps(receipt, indent=2) + '\n')
    # Frozen review evidence; compilation included the actual production header above.
    (output / 'runtime_frame_diagnostics.h.review-copy').write_bytes(before)
    passed = stable and all(r['exitCode'] == 0 for r in results)
    failures = [r['variant'] + ':' + r.get('case', 'compile') for r in results if r['exitCode']]
    print('sourceSHA256=' + receipt['sourceSHA256'])
    print('Frame capture ' + ('PASS' if passed else 'FAIL') + ': ' + str(len(cases)) +
          ' cases x plain/ASan+UBSan; wall-clock phases only; real header.')
    if failures: print('Failed: ' + ', '.join(failures))
    print('Evidence: ' + str(output))
    return 0 if passed else 1

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, help='Fresh evidence directory; refuses overwrite')
    parser.add_argument('--header', type=Path, default=HEADER, help='Actual production header by default; frozen negative control may override')
    parser.add_argument('--cases', nargs='+', choices=CASES, default=CASES)
    args = parser.parse_args()
    if args.output:
        raise SystemExit(run(args.output.resolve(), args.header.resolve(), args.cases))
    with tempfile.TemporaryDirectory(prefix='rpgmr-frame-capture-') as directory:
        raise SystemExit(run(Path(directory) / 'results', args.header.resolve(), args.cases))
