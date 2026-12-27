#include "shim.h"
#include "session-runtime.h"
#include <cstring>
/* Transparent test-only capture: actual permanent broker begin logic and
 * return values are unchanged. No private member/accessor in production. */
extern "C" uint64_t fixture_real_broker_begin(void);
static uint64_t capturedToken;
extern "C" uint64_t rpgmr_signal_broker_begin(void) {
    capturedToken=fixture_real_broker_begin();return capturedToken;
}
extern "C" uint64_t fixture_runtime_token(void) {return capturedToken;}
extern "C" void *fixture_runtime_new(void) {return new RPGMRPrivateRuntime;}
extern "C" int fixture_runtime_begin(void *p,void *image,const int *fds,const char *scenario,const char *nativePath) {
    RPGMRPrivateRuntime::Configuration c;
    c.environment={std::string("RPGMR_CLEANUP_SCENARIO=")+scenario,"LANG=C"};
    c.environment.push_back(std::string("RPGMR_NATIVE_FIXTURE=")+nativePath);
    c.privateDynamicLoading=true;
    c.defaultZone="GMT-2";
    c.localeName=!std::strcmp(scenario,"time-invalid")?"RPGMR_INVALID_LOCALE_XYZ_20261003":"C";
    return static_cast<RPGMRPrivateRuntime *>(p)->begin(image,c,fds);
}
extern "C" int fixture_runtime_verify_cleanup_boundary(void *p) {return static_cast<RPGMRPrivateRuntime *>(p)->verifyCleanupBoundary();}
extern "C" int fixture_runtime_retire(void *p) {return static_cast<RPGMRPrivateRuntime *>(p)->retireAfterCleanup();}
extern "C" int fixture_runtime_unloadable(void *p) {return static_cast<RPGMRPrivateRuntime *>(p)->canUnload();}
extern "C" int fixture_runtime_transferred(void *p) {return static_cast<RPGMRPrivateRuntime *>(p)->streamsTransferred();}
extern "C" int fixture_runtime_error(void *p) {return static_cast<RPGMRPrivateRuntime *>(p)->error();}
extern "C" int fixture_runtime_state(void *p) {return static_cast<int>(static_cast<RPGMRPrivateRuntime *>(p)->state());}
extern "C" const char *fixture_runtime_stage(void *p) {return static_cast<RPGMRPrivateRuntime *>(p)->stage();}
extern "C" void fixture_runtime_delete(void *p) {delete static_cast<RPGMRPrivateRuntime *>(p);}
