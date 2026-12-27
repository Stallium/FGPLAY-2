#!/usr/bin/env python3
"""Actual incident-recorder header with deterministic clocks, ASan/UBSan; no game/build/device."""
import argparse
import datetime
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
HEADER = ROOT / "ThirdParty/mkxp-z-apple-mobile/src/runtime_incident_recorder.h"
SOURCE = r'''
#include "runtime_incident_recorder.h"
#include <cassert>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <new>
static std::size_t allocations = 0, allocatedBytes = 0;
void *operator new(std::size_t n) {
 ++allocations; allocatedBytes += n;
 if (void *p = std::malloc(n ? n : 1)) return p;
 throw std::bad_alloc();
}
void *operator new[](std::size_t n) { return ::operator new(n); }
void operator delete(void *p) noexcept { std::free(p); }
void operator delete[](void *p) noexcept { std::free(p); }
void operator delete(void *p, std::size_t) noexcept { std::free(p); }
void operator delete[](void *p, std::size_t) noexcept { std::free(p); }
static void require(bool value, const char *message) {
 if (!value) { std::fprintf(stderr, "ASSERTION: %s\n", message); std::abort(); }
}
static RuntimeFrameSample frame(double time, double interval = 25,
                               unsigned flags = 0, unsigned fps = 40) {
 RuntimeFrameSample f;
 f.time = time; f.intervalMS = interval; f.targetFPS = fps; f.flags = flags;
 f.sequence = static_cast<std::uint64_t>(time * 1000000);
 return f;
}
static void boundary(RuntimeIncidentRecorder &r, double time) {
 r.record(frame(time, 25, RuntimeIncidentRecorder::Boundary));
}
static void normal() {
 for (unsigned fps : {40u, 50u, 60u}) for (int scale : {1000,1250,1500,2000}) {
  RuntimeIncidentRecorder r; r.enable(true); boundary(r, 100);
  const double rate = fps * scale / 1000.0;
  for (unsigned i = 1; i <= static_cast<unsigned>(rate * 12); ++i) {
   auto f = frame(100 + i / rate, 1000 / rate, 0, fps); f.scale = scale; r.record(f);
   require(r.size() == 0, "normal 40/50/60 cadence produced an incident");
  }
 }
}
static void timeWindow() {
 RuntimeIncidentRecorder r; r.enable(true);
 boundary(r, 0); boundary(r, 1); boundary(r, 60);
 require(r.bufferedFrames() == 3, "exactly 60 seconds must remain in inclusive ring");
 boundary(r, 60.000001);
 require(r.bufferedFrames() == 3, "sample older than 60 seconds was retained");
 boundary(r, 61.000001);
 require(r.bufferedFrames() == 3, "time expiry did not remove the one-second sample");
 require(!r.bufferWasTruncated(), "ordinary expiry incorrectly marked capacity truncation");
 RuntimeIncidentRecorder empty; empty.record(frame(100,100));
 require(empty.bufferedFrames() == 0 && empty.size() == 0, "disabled default records data");
}
static void flagsExcluded() {
 const unsigned flags[] = {RuntimeIncidentRecorder::Startup,RuntimeIncidentRecorder::Transition,
  RuntimeIncidentRecorder::Keyboard,RuntimeIncidentRecorder::Boundary,
  RuntimeIncidentRecorder::MultiplePresentations,
  RuntimeIncidentRecorder::FailedSwap,
  RuntimeIncidentRecorder::Transition | RuntimeIncidentRecorder::Keyboard};
 for (unsigned flag : flags) {
  RuntimeIncidentRecorder r; r.enable(true); boundary(r,0);
  for (int i=1;i<=8;++i) r.record(frame(i, 1000, flag));
  require(r.size()==0,"flagged phase triggered cadence incident");
  for (int i=1;i<=160;++i) r.record(frame(8+i/40.0,25));
  require(r.size()==0,"flagged time contaminated subsequent normal rate");
 }
}
static void noPresentation() {
 // Presentation omission is an ordinary turbo simulation tick, not an
 // excluded lifecycle phase. Both normal cadence and its incidents count.
 RuntimeIncidentRecorder r;r.enable(true);boundary(r,10);
 for(int i=1;i<=120;++i)r.record(frame(10+i/40.0,25,RuntimeIncidentRecorder::NoPresentation));
 require(r.size()==0,"normal omitted presentation produced incident");
 r.record(frame(13.1,100,RuntimeIncidentRecorder::NoPresentation));
 require(r.size()==1,"anomalous omitted presentation ignored logical cadence");
 require(r.capturedEpisodes()[0].frames.back().flags==RuntimeIncidentRecorder::NoPresentation,
         "incident discarded omission flag");
 RuntimeIncidentRecorder slow;slow.enable(true);boundary(slow,100);
 for(int i=1;i<=72;++i)slow.record(frame(100+i*.028,28,RuntimeIncidentRecorder::NoPresentation));
 require(slow.size()==1,"omitted presentation ticks not included in low-rate window");
}
static void slowRate() {
 RuntimeIncidentRecorder r; r.enable(true); boundary(r,100);
 for (int i=1;i<=71;++i) {
  r.record(frame(100+i*.028,28));
  require(r.size()==0,"low-rate incident before two seconds of observations");
 }
 r.record(frame(102.016,28));
 require(r.size()==1,"sustained low cadence missed without a 1.5T individual spike");
 require(r.capturedEpisodes()[0].trigger>=102,"low-rate trigger before full window");
 for (const auto &f:r.capturedEpisodes()[0].frames)
  require(f.flags || f.intervalMS<=37.5,"slow-rate fixture accidentally contains a spike");
}
static void threshold() {
 RuntimeIncidentRecorder r; r.enable(true); boundary(r,1);
 r.record(frame(1.025,37.5));
 require(r.size()==0,"exact 1.5T threshold should not trigger");
 r.record(frame(1.050,37.500001));
 require(r.size()==1,"strictly greater than 1.5T should trigger");
}
static void episodeWindow() {
 RuntimeIncidentRecorder r; r.enable(true);
 for (int i=0;i<=5;++i) boundary(r,i);
 r.record(frame(6,100));
 require(r.size()==1,"spike did not create episode");
 const auto &e=r.capturedEpisodes()[0];
 require(e.frames.size()==6 && e.frames.front().time==1 && e.frames.back().time==6,
         "pre-window must include exactly trigger-5 and exclude earlier frames");
 boundary(r,11); require(e.frames.back().time==11,"exact trigger+5 post frame excluded");
 const auto size=e.frames.size(); boundary(r,11.000001);
 require(e.frames.size()==size,"frame beyond trigger+5 included");
}
static void episodeLimit() {
 RuntimeIncidentRecorder r; r.enable(true); boundary(r,0);
 r.record(frame(1,100)); boundary(r,6.000001);
 r.record(frame(10.999999,100));
 require(r.size()==1,"cooldown permits early second episode");
 r.record(frame(11,100)); require(r.size()==2,"exact ten-second cooldown not admitted");
 boundary(r,16.000001); r.record(frame(21,100));
 require(r.size()==3,"third incident not admitted");
 boundary(r,26.000001); r.record(frame(31,100));
 require(r.size()==3,"fourth incident exceeded maximum three episodes");
 for (const auto &e:r.capturedEpisodes()) require(e.frames.size()<=2048,"episode exceeded record cap");
}
static void overlap() {
 RuntimeIncidentRecorder r; r.enable(true); boundary(r,10); r.record(frame(10.025,100));
 const unsigned both=RuntimeIncidentRecorder::Keyboard|RuntimeIncidentRecorder::Transition;
 auto f=frame(10.050,90,both); f.renderMS=7;f.updateBeforePacingMS=9;
 f.limiterMS=8;f.gateMS=3;f.swapMS=4;f.tailMS=4;f.updateMS=28;
 r.record(f);
 const auto &saved=r.capturedEpisodes()[0].frames.back();
 require(saved.flags==both,"overlapping phase flags lost");
 require(saved.renderMS==7 && saved.updateBeforePacingMS==9,"subset phase values changed");
 require(std::fabs(saved.updateBeforePacingMS+saved.limiterMS+saved.gateMS+
                   saved.swapMS+saved.tailMS-saved.updateMS)<1e-9,
         "phase total double-counted render subset");
 require(r.size()==1,"phase during capture created extra episode");
}
static void storage() {
 struct Guarded { std::uint64_t before=0x123456789abcdef0ULL;
  RuntimeIncidentRecorder recorder; std::uint64_t after=0x0fedcba987654321ULL; } g;
 auto &r=g.recorder; const auto bytesBefore=allocatedBytes;
 r.enable(true); const auto steadyAllocations=allocations;
 const auto reservedBytes=allocatedBytes-bytesBefore;
 require(reservedBytes+sizeof(g)<=8*1024*1024,"complete reserved capture exceeds 8 MiB");
 boundary(r,0);
 for (int episode=0;episode<3;++episode) {
  const double trigger=10+episode*20;
  for (int i=0;i<2200;++i) boundary(r,trigger-5+i/440.0);
  r.record(frame(trigger,100));
  for (int i=1;i<=2200;++i) boundary(r,trigger+i/440.0);
  boundary(r,trigger+5.000001);
 }
 require(r.size()==3,"dense capture did not produce all three episodes");
 for (const auto &e:r.capturedEpisodes())
  require(e.frames.size()==2048 && e.truncated,"episode cap lacks bounded truncation");
 for (std::size_t i=0;i<RuntimeIncidentRecorder::ringCapacity+1;++i) boundary(r,60+i*.000001);
 require(r.bufferedFrames()==RuntimeIncidentRecorder::ringCapacity && r.bufferWasTruncated(),
         "record-count cap failed at high submission rate");
 require(allocations==steadyAllocations,"record/capture allocated after preparation");
 require(g.before==0x123456789abcdef0ULL && g.after==0x0fedcba987654321ULL,"recorder overwrote canaries");
 std::printf("prepared_bytes=%zu steady_new_allocations=%zu\n",reservedBytes,allocations-steadyAllocations);
}
static void disableClear() {
 RuntimeIncidentRecorder r; r.enable(true); boundary(r,0);r.record(frame(1,100));
 for (std::size_t i=0;i<RuntimeIncidentRecorder::ringCapacity+1;++i) boundary(r,1+i*.000001);
 require(r.size()==1 && r.bufferWasTruncated(),"reset fixture did not establish dirty state");
 r.enable(false);
 require(!r.isEnabled() && r.size()==0 && r.bufferedFrames()==0,"disable retained counts");
 require(!r.bufferWasTruncated(),"disable retained truncation from previous session");
 for (const auto &e:r.capturedEpisodes())
  require(e.frames.empty() && !e.truncated && e.trigger==0,"disable retained episode metadata");
 r.record(frame(100,100));require(r.bufferedFrames()==0,"disabled record mutates buffer");
 r.enable(true);boundary(r,2);r.record(frame(2.025,100));
 require(r.size()==1,"new session inherited old collecting/cooldown state");
}
static void initialEpoch() {
 RuntimeIncidentRecorder r;r.enable(true);
 r.record(frame(1000,25));
 require(r.size()==0,"first valid frame triggered low rate using time since process zero");
 for (int i=1;i<=120;++i)r.record(frame(1000+i/40.0,25));
 require(r.size()==0,"normal initial epoch accumulated phantom rate debt");
}
int main(int argc,char **argv) {
 if(argc!=2)return 2;const char *name=argv[1];
 if(!std::strcmp(name,"normal"))normal();
 else if(!std::strcmp(name,"time-window"))timeWindow();
 else if(!std::strcmp(name,"phase-excluded"))flagsExcluded();
 else if(!std::strcmp(name,"no-presentation"))noPresentation();
 else if(!std::strcmp(name,"slow-rate"))slowRate();
 else if(!std::strcmp(name,"threshold"))threshold();
 else if(!std::strcmp(name,"episode-window"))episodeWindow();
 else if(!std::strcmp(name,"episode-limit"))episodeLimit();
 else if(!std::strcmp(name,"scope-overlap"))overlap();
 else if(!std::strcmp(name,"storage"))storage();
 else if(!std::strcmp(name,"disable-clear"))disableClear();
 else if(!std::strcmp(name,"initial-epoch"))initialEpoch();
 else return 2;
 std::printf("PASS %s\n",name);return 0;
}
'''
CASES = ("normal", "time-window", "phase-excluded", "no-presentation", "slow-rate", "threshold",
         "episode-window", "episode-limit", "scope-overlap", "storage",
         "disable-clear", "initial-epoch")


def run(output, header, cases):
    output.mkdir(parents=True, exist_ok=False)
    before = header.read_bytes()
    frozen = output / "runtime_incident_recorder.h"
    frozen.write_bytes(before)
    source = output / "fixture.cpp"
    source.write_text(SOURCE)
    results = []
    for variant, flags in (("plain", []), ("asan-ubsan", ["-fsanitize=address,undefined",
                            "-fno-sanitize-recover=all", "-fno-omit-frame-pointer"])):
        executable = output / variant
        command = ["xcrun", "clang++", "-std=c++17", "-Wall", "-Wextra", "-Werror",
                   "-O1", "-g", *flags, "-I", str(output), str(source), "-o", str(executable)]
        compiled = subprocess.run(command, capture_output=True, text=True, timeout=40)
        (output / (variant + "-build.stdout")).write_text(compiled.stdout)
        (output / (variant + "-build.stderr")).write_text(compiled.stderr)
        results.append({"kind": "compile", "variant": variant,
                        "exitCode": compiled.returncode, "command": command})
        if compiled.returncode:
            print(compiled.stderr, flush=True)
            continue
        for case in cases:
            result = subprocess.run([str(executable), case], capture_output=True,
                                    text=True, timeout=15)
            stem = variant + "-" + case
            (output / (stem + ".stdout")).write_text(result.stdout)
            (output / (stem + ".stderr")).write_text(result.stderr)
            results.append({"kind": "case", "variant": variant, "case": case,
                            "exitCode": result.returncode,
                            "stdout": stem + ".stdout", "stderr": stem + ".stderr"})
            print(variant + ": " + (result.stdout.strip() or "FAIL " + case), flush=True)
            if result.returncode:
                print(result.stderr.strip(), flush=True)
    stable = header.read_bytes() == before
    complete = sum(r["kind"] == "case" for r in results) == 2 * len(cases)
    passed = complete and all(r["exitCode"] == 0 for r in results)
    receipt = {"timeUTC": datetime.datetime.now(datetime.timezone.utc).isoformat(),
               "sourceHeader": str(header), "sourceSHA256": hashlib.sha256(before).hexdigest(),
               "sourceStableDuringRun": stable, "fixtureSHA256": hashlib.sha256(SOURCE.encode()).hexdigest(),
               "results": results, "passForFrozenSource": passed,
               "engineOrDeviceExecuted": False,
               "scope": "Actual header frozen unchanged; deterministic samples; plain and ASan/UBSan."}
    (output / "receipt.json").write_text(json.dumps(receipt, indent=2) + "\n")
    print("sourceSHA256=" + receipt["sourceSHA256"], flush=True)
    print("Evidence: " + str(output), flush=True)
    if not stable:
        print("Production header changed concurrently; these results apply to the frozen hash only.", flush=True)
    return 0 if passed and stable else 1


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, help="Fresh evidence directory; refuses overwrite")
    parser.add_argument("--header", type=Path, default=HEADER)
    parser.add_argument("--cases", nargs="+", choices=CASES, default=CASES)
    args = parser.parse_args()
    if args.output:
        raise SystemExit(run(args.output.resolve(), args.header.resolve(), args.cases))
    with tempfile.TemporaryDirectory(prefix="rpgmr-incidents-fixture-") as temporary:
        raise SystemExit(run(Path(temporary) / "results", args.header.resolve(), args.cases))
