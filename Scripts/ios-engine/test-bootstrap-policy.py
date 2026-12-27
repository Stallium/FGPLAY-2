#!/usr/bin/env python3
"""Fast CI policy-only fixture: real bundled failure boundary, explicit Ruby fakes.
No Ruby ABI/GC/script compatibility claim. Real MRI probes live in test-script-evaluation.py.
"""
from pathlib import Path
import subprocess
import tempfile

root=Path(__file__).resolve().parents[2]
source=(root/'ThirdParty/mkxp-z-apple-mobile/binding/script-bootstrap.cpp').read_text()
body=source[source.index('static bool isGenericProfile'):source.index('void loadEnginePreloads()')]
harness=r'''
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#include <stdexcept>
#include <cstdio>
using VALUE=uintptr_t;
const VALUE Qnil=0;
static int mode,errorRestores;
static VALUE pending=77;
static std::vector<std::string> logs;
static void check(bool value,const char *message) { if(!value)throw std::runtime_error(message); }
struct Exception:std::runtime_error {
    enum {MKXPError};
    Exception(int,const char *,const char *name,const char *detail):std::runtime_error(std::string(name)+": "+detail){}
};
struct DebugWriter {template<class T> DebugWriter &operator<<(const T &){return *this;}};
static DebugWriter Debug(){return {};}
static void mkxp_debugLog(const char *tag,const char *,const char *text){logs.emplace_back(std::string(tag)+":"+text);}
namespace mkxp_fs {
static std::string contentsOfAssetAsString(const char *,const char *) {
    if(mode==3)throw std::runtime_error("read error");
    return mode==2?"":"synthetic script bytes, not interpreted";
}
}
static VALUE rb_utf8_str_new(const char *,long){return 1;}
static VALUE g_topSelf=Qnil;
namespace RPGMRRubyScriptEvaluation {
static void bytes(VALUE,const char *,size_t,const char *,size_t,VALUE(*)(const char *,long),int *state) {
    *state=(mode==1||mode==4)?1:0;
    if(*state)pending=mode==4?Qnil:1;
}
}
namespace RPGMRRubyExceptionReport {
static VALUE pendingError(){return pending;}
static void restoreError(VALUE previous){pending=previous;++errorRestores;}
static std::string summary(VALUE exc,int state){return exc==Qnil?"Ruby state="+std::to_string(state):"fake exception: fake detail";}
}
'''
tests=r'''
int main() {
    setenv("MKXPZ_CERTIFIED_RUNTIME_PROFILE","pokemon_uranium",1);
    check(isRequiredCompatibilityScript("pokemon_graphics_compat"),"required graphics hook");
    check(isRequiredCompatibilityScript("pokemon_input"),"required input hook");
    check(isRequiredCompatibilityScript("text_input_compat"),"required capability text adapter");
    check(!isRequiredCompatibilityScript("pokemon_online_stubs"),"optional online hook");
    int blocked=0,optional=0;
    for(mode=0;mode!=5;++mode) {
        pending=77;bool enteredMain=false;
        try{runBundledScript("Postload","pokemon_graphics_compat","POSTLOAD");enteredMain=true;}
        catch(const Exception &error){++blocked;check(std::string(error.what()).find("pokemon_graphics_compat")!=std::string::npos,"native failure context");}
        check(enteredMain==(mode==0),"required failure entered Main");
        check(pending==77,"required path failed to restore prior error");
        runBundledScript("Postload","pokemon_online_stubs","POSTLOAD");++optional;
        check(pending==77,"optional path overwrote prior error");
    }
    check(errorRestores==10,"each required/optional case must restore prior error");
    setenv("MKXPZ_CERTIFIED_RUNTIME_PROFILE","generic_xp_fixture",1);
    check(isRequiredCompatibilityScript("platform_compat")&&!isRequiredCompatibilityScript("pokemon_input"),"generic XP policy");
    check(isRequiredCompatibilityScript("text_input_compat"),"generic XP must load text adapter");
    mode=1;pending=77;bool textEnteredMain=false;
    try{runBundledScript("Postload","text_input_compat","POSTLOAD");textEnteredMain=true;}
    catch(const Exception &error){check(std::string(error.what()).find("text_input_compat")!=std::string::npos,"text adapter failure context");}
    check(!textEnteredMain&&pending==77,"required generic text adapter failure entered Main");
    setenv("MKXPZ_CERTIFIED_RUNTIME_PROFILE","generic_essentials_ruby18_v1",1);
    check(isRequiredCompatibilityScript("platform_compat")&&isRequiredCompatibilityScript("text_input_compat"),
          "generic Essentials keeps the platform contract required");
    check(!isRequiredCompatibilityScript("pokemon_input")&&!isRequiredCompatibilityScript("pokemon_graphics_compat"),
          "generic Essentials adapters must stay optional for unknown forks");
    check(isGenericProfile("generic_essentials_ruby30_v1")&&!isGenericCoreProfile("generic_essentials_ruby30_v1"),
          "generic Essentials is generic but not the core tier");
    check(isGenericCoreProfile("generic_xp_ruby18_v1")&&!isGenericProfile("pokemon_titan"),"tier helpers");
    unsetenv("MKXPZ_CERTIFIED_RUNTIME_PROFILE");mode=1;pending=88;
    runBundledScript("Postload","pokemon_graphics_compat","POSTLOAD");
    check(pending==88,"uncertified optional error restoration");
    bool nilStateLogged=false;
    for(const auto &line:logs)if(line.find("Ruby state=1")!=std::string::npos)nilStateLogged=true;
    check(nilStateLogged,"Ruby state without exception not diagnosed");
    std::printf("PASS policy-only fakes: success/Ruby-state/empty/read-failure/nil-exception; blocked=%d optional=%d restores=%d\n",blocked,optional,errorRestores);
}
'''
with tempfile.TemporaryDirectory(prefix='rpgmr-bootstrap-policy-') as directory:
    path=Path(directory);(path/'test.cpp').write_text(harness+body+tests)
    subprocess.run(['xcrun','clang++','-std=c++17','-Wall','-Wextra','-Werror','-fsanitize=undefined',
                    str(path/'test.cpp'),'-o',str(path/'test')],check=True,timeout=30)
    subprocess.run([str(path/'test')],check=True,timeout=15)
print('Bundled script policy PASS (explicit Ruby fakes; no MRI ABI/GC execution).')
