#ifndef RPGMR_RUNTIME_ACTIVITY_H
#define RPGMR_RUNTIME_ACTIVITY_H
#include "app_bridge.h"
#include <chrono>
class RuntimeActivityScope {
    bool enabled;
    std::chrono::steady_clock::time_point began;
public:
    RuntimeActivityScope() : enabled(mkxp_getFrameDiagnosticsEnabled() != 0) {
        if (enabled) began = std::chrono::steady_clock::now();
    }
    ~RuntimeActivityScope() {
        if (enabled) mkxp_recordRuntimeActivity(0,
            std::chrono::duration<double, std::milli>(
                std::chrono::steady_clock::now() - began).count());
    }
};
#endif
