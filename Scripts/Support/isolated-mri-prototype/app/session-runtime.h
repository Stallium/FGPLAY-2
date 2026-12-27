// Permanent-host lifecycle for the fully private image profile. The caller
// verifies the image ABI/manifest and owns engine callbacks, renderer and cwd.
#pragma once
#include "session-signal-domain.h"
#include "session-dynamic-loader.h"
#include <string>
#include <vector>

class RPGMRPrivateRuntime final {
public:
    enum class State { fresh, ready, retired, quarantined };
    struct Configuration {
        std::vector<std::string> environment;
        std::string defaultZone;
        std::string localeName;
        bool privateDynamicLoading = false;
    };

    RPGMRPrivateRuntime() = default;
    RPGMRPrivateRuntime(const RPGMRPrivateRuntime &) = delete;
    RPGMRPrivateRuntime &operator=(const RPGMRPrivateRuntime &) = delete;

    // The caller exclusively owns a newly mapped, verified private image;
    // do not pass an image used by a different lifecycle object. Broker
    // installation is a permanent, controlled startup operation and must
    // precede this call. Descriptors are fresh session opens >=3; they
    // transfer to the image only when streamsTransferred() becomes true.
    // Neither this object nor its destructor closes caller-owned descriptors.
    bool begin(void *image, const Configuration &, const int descriptors[3]);

    // Check on the Ruby owner before destroying any engine resources. A
    // normal binding return alone is not proof that its workers are joined.
    bool verifyCleanupBoundary();

    // The caller has returned from binding->execute, completed Ruby cleanup
    // and drained every host callback/resource that can touch this image.
    // A failed gate pins the image; never call dlclose after false.
    bool retireAfterCleanup();
    void quarantine() noexcept;
    State state() const noexcept { return state_; }
    bool canUnload() const noexcept { return state_ == State::retired; }
    bool streamsTransferred() const noexcept { return streamsTransferred_; }
    int error() const noexcept { return error_; }
    const char *stage() const noexcept { return stage_; }

    // No automatic teardown: unwinding a native exception does not prove
    // that Ruby frames, workers or foreign callbacks have ended.
    ~RPGMRPrivateRuntime() = default;

private:
    struct API {
        int (*environmentInitialize)(const char *const *, size_t) = nullptr;
        void (*environmentDestroy)() = nullptr;
        int (*stdioInitialize)(const int *) = nullptr;
        int (*stdioDestroy)() = nullptr;
        unsigned (*timeABI)() = nullptr;
        int (*timeInitialize)(const char *, const char *) = nullptr;
        int (*timeDestroy)() = nullptr;
        int (*timeReady)() = nullptr;
        int (*signalsInitialize)(const RPGMRSignalHostV1 *) = nullptr;
        int (*signalsEnter)() = nullptr;
        int (*signalsDisarm)() = nullptr;
        int (*signalsLeave)() = nullptr;
        int (*signalsFinish)() = nullptr;
        unsigned (*pendingWorkers)() = nullptr;
        int (*cleanupComplete)() = nullptr;
        void (*disposeTLS)() = nullptr;
        int (*dynamicInitialize)(const RPGMRDynamicLoaderHostV1 *) = nullptr;
        int (*dynamicSeal)() = nullptr;
        int (*dynamicDestroy)() = nullptr;
        unsigned (*dynamicState)() = nullptr;
    } api_;
    State state_ = State::fresh;
    int error_ = 0;
    const char *stage_ = "fresh";
    pthread_t owner_{};
    uint64_t token_ = 0;
    sigset_t ownerMask_{};
    stack_t ownerStack_{};
    bool signalsInitialized_ = false, entered_ = false;
    bool environmentInitialized_ = false, timeInitialized_ = false;
    bool streamsTransferred_ = false;
    bool dynamicInitialized_ = false;

    bool resolve(void *image, bool privateDynamicLoading);
    bool fail(const char *stage, int error) noexcept;
    bool rollbackBeforeRuby(const char *stage, int error);
    bool retire(bool rubyWasInitialized);
    bool restoreOwnerContext();
};
