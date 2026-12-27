#ifndef RPGMR_RUNTIME_SESSION_OPTIONS_H
#define RPGMR_RUNTIME_SESSION_OPTIONS_H
#include <string>
#ifdef __APPLE__
#include <TargetConditionals.h>
#endif

// Permanent host's owned copy of per-game options. Copying a snapshot avoids
// borrowing CString arguments from Swift and never consults or rewrites the
// process environment. Guest ENV is built separately from this same snapshot.
struct RPGMRRuntimeSessionOptions {
    std::string certifiedProfile;
    std::string audioEffectResampler = "default";
    bool certifiedOffline = false;
    // The player may let the game reach the internet (asked on first use).
    bool gameOnline = false;
    bool audioOutputLimiter = false;
    bool audioDiagnostics = false;
};

RPGMRRuntimeSessionOptions mkxp_copyRuntimeSessionOptions();
#endif
