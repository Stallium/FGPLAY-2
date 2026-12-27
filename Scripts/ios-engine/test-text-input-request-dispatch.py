#!/usr/bin/env python3
"""Actual native text request dispatch/visibility bodies, deterministic SDL doubles.

No full app/engine, UIKit responder, game or device execution. The reconstructed
negative clears the queue on repeated intent and must fail the retention check.
"""
import hashlib
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
EVENT = ROOT / "ThirdParty/mkxp-z-apple-mobile/src/eventthread.cpp"
BRIDGE = ROOT / "ThirdParty/mkxp-z-apple-mobile/src/app_bridge.cpp"


def function(source, signature):
    start = source.index(signature)
    cursor = source.index("{", start)
    depth = 1
    while depth:
        cursor += 1
        depth += (source[cursor] == "{") - (source[cursor] == "}")
    return source[start:cursor + 1]


PRELUDE = r'''
#include <atomic>
#include <iostream>
#include <stdexcept>
#include <string>
static unsigned starts=0,stops=0,rectangles=0,callbacks=0,resets=0,signposts=0;
static std::atomic<bool> s_gameTextInputIntent{false};
static std::atomic<int> s_manualKeyboardVisibility{-1};
struct Callback { void fire(int){ ++callbacks; } } s_textInputModeCb;
static void mkxp_requestFrameTimingReset(){ ++resets; }
static void recordTextInputModeSignpost(bool){ ++signposts; }
struct SDL_Rect { int x,y,w,h; };
static void SDL_SetTextInputRect(const SDL_Rect*){ ++rectangles; }
static void SDL_StartTextInput(){ ++starts; }
static void SDL_StopTextInput(){ ++stops; }
enum { REQUEST_TEXTMODE };
struct SDL_Event { struct { int code; } user; };
static void check(bool ok,const char* name){ if(!ok)throw std::runtime_error(name); }
'''
CASES = r'''
int main(){
 try {
  Fixture f; f.textInputBuffer="old"; f.dispatch(1);
  check(f.textInputBuffer.empty() && f.textInputModeActive,"fresh-open clears old queue");
  check(starts==1 && rectangles==1 && callbacks==1 && resets==1 && signposts==1,"initial session boundary");
  f.textInputBuffer="\xc3\xb1\xc3\xa1"; f.dispatch(1);
  check(f.textInputBuffer=="\xc3\xb1\xc3\xa1","repeated intent preserves queued Unicode");
  check(starts==2 && rectangles==1 && callbacks==2 && resets==1 && signposts==1,"repeat refreshes responder without new boundary");
  s_manualKeyboardVisibility=0; f.dispatch(1);
  check(f.textInputBuffer=="\xc3\xb1\xc3\xa1" && f.textInputModeActive && s_gameTextInputIntent,"manual hide retains Ruby consumer and queue");
  check(stops==1 && callbacks==3 && resets==1,"manual hide respects visibility override");
  f.dispatch(0);
  check(f.textInputBuffer.empty() && !f.textInputModeActive && !s_gameTextInputIntent,"close clears stale text");
  check(s_manualKeyboardVisibility==-1 && stops==2 && signposts==2,"close releases override");
  s_manualKeyboardVisibility=1; f.textInputBuffer="stale"; f.dispatch(0);
  check(starts==3 && !f.textInputModeActive && f.textInputBuffer.empty(),"host show stays separate from game intent");
  f.dispatch(1);
  check(starts==4 && rectangles==2 && resets==2 && signposts==3,"reopen starts exactly one new session");
  f.lockText(true); f.lockText(false);
  check(f.lockBalance==0,"text locks balanced");
  std::cout<<"PASS native text request dispatch: Unicode retention, repeated UIKit refresh, intent boundary, manual overrides, close/reopen\n";
  return 0;
 } catch(const std::exception& e){std::cerr<<"FAIL "<<e.what()<<"\n";return 1;}
}
'''


def main():
    pins = {path: path.read_bytes() for path in (EVENT, BRIDGE)}
    event, bridge = pins[EVENT].decode(), pins[BRIDGE].decode()
    start = event.index("                    case REQUEST_TEXTMODE : {")
    end = event.index("                    case REQUEST_MESSAGEBOX", start)
    dispatch = event[start:end]
    common = PRELUDE + function(bridge, "void mkxp_fireTextInputModeCallback(int active)")
    common += "\n" + function(bridge, "int mkxp_resolveTextInputVisibility(int gameIntent)")
    def unit(body):
        return common + '\nstruct Fixture { bool textInputModeActive=false; std::string textInputBuffer; int lockBalance=0; void lockText(bool lock){lockBalance+=lock?1:-1;} void dispatch(int intent){ SDL_Event event{}; event.user.code=intent; switch(REQUEST_TEXTMODE){\n' + body + "\n}}};\n" + CASES
    with tempfile.TemporaryDirectory(prefix="rpgmr-text-request-") as directory:
        folder = Path(directory)
        for label, body in (("current", dispatch), ("reconstructed-clear-on-repeat", dispatch.replace(
            "const bool show = mkxp_resolveTextInputVisibility(event.user.code);",
            "const bool show = mkxp_resolveTextInputVisibility(event.user.code); textInputBuffer.clear();"))):
            source, binary = folder / (label + ".cpp"), folder / label
            source.write_text(unit(body))
            subprocess.run(["xcrun", "clang++", "-std=c++14", "-Wall", "-Wextra", "-Werror",
                            "-fsanitize=undefined", "-fno-sanitize-recover=all", str(source), "-o", str(binary)],
                           check=True, timeout=30)
            result = subprocess.run([str(binary)], capture_output=True, text=True, timeout=5)
            if label == "current":
                print(result.stdout.rstrip(), flush=True)
                if result.returncode:
                    raise RuntimeError(result.stderr)
            elif result.returncode != 1 or "repeated intent preserves queued Unicode" not in result.stderr:
                raise RuntimeError("Negative control did not discriminate queue regression")
            else:
                print("EXPECTED reconstructed negative: repeat cleared queued Unicode", flush=True)
    for path, original in pins.items():
        if path.read_bytes() != original:
            raise RuntimeError("Native source changed during validation: " + str(path))
        print(path.name + " sourceSHA256=" + hashlib.sha256(original).hexdigest(), flush=True)


if __name__ == "__main__":
    main()
