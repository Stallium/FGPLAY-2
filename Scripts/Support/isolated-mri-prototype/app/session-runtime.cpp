#include "session-runtime.h"
#include "session-signal-broker.h"
#include <cerrno>
#include <dlfcn.h>

bool RPGMRPrivateRuntime::fail(const char *stage, int error) noexcept {
    stage_ = stage;
    error_ = error ? error : EIO;
    state_ = State::quarantined;
    return false;
}

void RPGMRPrivateRuntime::quarantine() noexcept {
    fail("native-failure", EBUSY);
}

bool RPGMRPrivateRuntime::resolve(void *image, bool privateDynamicLoading) {
#define REQUIRED(field, symbol) \
    api_.field = reinterpret_cast<decltype(api_.field)>(dlsym(image, symbol)); \
    if (!api_.field) return false
    REQUIRED(environmentInitialize, "rpgmr_session_environment_initialize");
    REQUIRED(environmentDestroy, "rpgmr_session_environment_destroy");
    REQUIRED(stdioInitialize, "rpgmr_session_stdio_initialize");
    REQUIRED(stdioDestroy, "rpgmr_session_stdio_destroy");
    REQUIRED(timeABI, "rpgmr_session_time_abi");
    REQUIRED(timeInitialize, "rpgmr_session_time_initialize");
    REQUIRED(timeDestroy, "rpgmr_session_time_destroy");
    REQUIRED(timeReady, "rpgmr_session_time_ready");
    REQUIRED(signalsInitialize, "rpgmr_session_signals_initialize");
    REQUIRED(signalsEnter, "rpgmr_session_signals_enter");
    REQUIRED(signalsDisarm, "rpgmr_session_signals_disarm");
    REQUIRED(signalsLeave, "rpgmr_session_signals_leave");
    REQUIRED(signalsFinish, "rpgmr_session_signals_finish");
    REQUIRED(pendingWorkers, "rpgmr_session_signals_pending_workers");
    REQUIRED(cleanupComplete, "rpgmr_session_cleanup_complete");
    REQUIRED(disposeTLS, "rpgmr_dispose_native_tls");
    if (privateDynamicLoading) {
        REQUIRED(dynamicInitialize, "rpgmr_session_dynamic_loader_initialize");
        REQUIRED(dynamicSeal, "rpgmr_session_dynamic_loader_seal");
        REQUIRED(dynamicDestroy, "rpgmr_session_dynamic_loader_destroy");
        REQUIRED(dynamicState, "rpgmr_session_dynamic_loader_state");
    }
#undef REQUIRED
    return api_.timeABI() == 1;
}

bool RPGMRPrivateRuntime::begin(void *image, const Configuration &config,
                               const int descriptors[3]) {
    if (state_ != State::fresh) { error_ = EALREADY; return false; }
    // Build the non-owning argument vector before acquiring any native lease.
    // The private ENV initializer copies every string synchronously.
    std::vector<const char *> entries;
    entries.reserve(config.environment.size());
    for (const auto &entry : config.environment) entries.push_back(entry.c_str());
    if (!image || !descriptors || config.defaultZone.empty() || config.localeName.empty()) {
        state_ = State::retired; stage_ = "configuration"; error_ = EINVAL; return false;
    }
    if (!resolve(image, config.privateDynamicLoading)) {
        state_ = State::retired; stage_ = "image-contract"; error_ = ENOTSUP; return false;
    }
    // A reused/partly initialized image is not a failed fresh preflight. Its
    // resources may still have callers, so a new object cannot unload it.
    if (api_.timeReady() || api_.pendingWorkers() || api_.cleanupComplete() ||
        (api_.dynamicState && api_.dynamicState()))
        return fail("image-already-used", EALREADY);
    owner_ = pthread_self();
    if (sigaltstack(nullptr, &ownerStack_)) {
        state_ = State::retired; stage_ = "owner-stack"; error_ = errno; return false;
    }
    int maskError = pthread_sigmask(SIG_SETMASK, nullptr, &ownerMask_);
    if (maskError) {
        state_ = State::retired; stage_ = "owner-mask"; error_ = maskError; return false;
    }
    if (rpgmr_signal_broker_validate()) {
        state_ = State::retired; stage_ = "broker-validation"; error_ = errno; return false;
    }
    token_ = rpgmr_signal_broker_begin();
    if (!token_) {
        state_ = State::retired; stage_ = "broker-admission"; error_ = errno; return false;
    }
    if (api_.dynamicInitialize) {
        const RPGMRDynamicLoaderHostV1 callbacks = {
            1, sizeof(RPGMRDynamicLoaderHostV1), dlopen, dlerror
        };
        if (api_.dynamicInitialize(&callbacks)) return rollbackBeforeRuby("dynamic-initialize", errno);
        dynamicInitialized_ = true;
    }
    const RPGMRSignalHostV1 callbacks = {
        1, sizeof(RPGMRSignalHostV1), token_, rpgmr_signal_broker_bind,
        rpgmr_signal_broker_unbind, rpgmr_signal_broker_wake,
        rpgmr_signal_broker_current, rpgmr_signal_broker_lease_count, pthread_create
    };
    if (api_.signalsInitialize(&callbacks)) return rollbackBeforeRuby("signals-initialize", errno);
    signalsInitialized_ = true;
    if (api_.signalsEnter()) return rollbackBeforeRuby("signals-enter", errno);
    entered_ = true;
    if (api_.environmentInitialize(entries.data(), entries.size()))
        return rollbackBeforeRuby("environment-initialize", errno);
    environmentInitialized_ = true;
    if (api_.stdioInitialize(descriptors)) return rollbackBeforeRuby("stdio-initialize", errno);
    streamsTransferred_ = true;
    if (api_.timeInitialize(config.defaultZone.c_str(), config.localeName.c_str()))
        return rollbackBeforeRuby("time-initialize", errno);
    timeInitialized_ = true;
    if (api_.dynamicSeal && api_.dynamicSeal())
        return rollbackBeforeRuby("dynamic-seal", errno);
    stage_ = "ready";
    state_ = State::ready;
    return true;
}

bool RPGMRPrivateRuntime::rollbackBeforeRuby(const char *stage, int error) {
    // An initialized domain that could not bind must remain mapped: its
    // lifecycle cannot be retired through the owner-only disarm contract.
    if (signalsInitialized_ && !entered_) return fail(stage, error);
    if (!signalsInitialized_) {
        if (dynamicInitialized_) {
            if (api_.dynamicDestroy()) return fail("dynamic-rollback", errno);
            dynamicInitialized_ = false;
        }
        if (rpgmr_signal_broker_finish(token_)) return fail("broker-rollback", errno);
        token_ = 0;
        state_ = State::retired;
    } else if (!retire(false)) return false;
    stage_ = stage;
    error_ = error;
    return false;
}

bool RPGMRPrivateRuntime::restoreOwnerContext() {
    stack_t stack = ownerStack_;
    if ((stack.ss_flags & SS_DISABLE) && stack.ss_size < MINSIGSTKSZ)
        stack.ss_size = MINSIGSTKSZ;
    if (sigaltstack(&stack, nullptr)) return fail("owner-stack-restore", errno);
    const int error = pthread_sigmask(SIG_SETMASK, &ownerMask_, nullptr);
    return error ? fail("owner-mask-restore", error) : true;
}

bool RPGMRPrivateRuntime::retire(bool rubyWasInitialized) {
    if (!pthread_equal(owner_, pthread_self())) return fail("owner-thread", EPERM);
    if (!entered_ || !rpgmr_signal_broker_current(token_) ||
        rpgmr_signal_broker_lease_count(token_) != 1 || api_.pendingWorkers())
        return fail("worker-quiescence", EBUSY);
    if (rubyWasInitialized) {
        if (!api_.cleanupComplete()) return fail("ruby-cleanup-incomplete", EBUSY);
        // The fully private core already disarmed before freeing its VM.
    } else if (api_.signalsDisarm()) return fail("signals-disarm", errno);

    // Ruby may have owned/freed its signal stack. No reserved callback may
    // use that stack between native disposal and the owner's restoration.
    sigset_t reserved;
    sigemptyset(&reserved);
    for (int sig : {SIGVTALRM, SIGBUS, SIGSEGV, SIGILL, SIGFPE, SIGPIPE, SIGSYS})
        sigaddset(&reserved, sig);
    const int maskError = pthread_sigmask(SIG_BLOCK, &reserved, nullptr);
    if (maskError) return fail("disposal-mask", maskError);
    if (timeInitialized_) {
        if (api_.timeDestroy()) return fail("time-destroy", errno);
        timeInitialized_ = false;
    }
    if (rubyWasInitialized) {
        api_.disposeTLS(); // also retires private ENV before the VM arena
        environmentInitialized_ = false;
    } else if (environmentInitialized_) {
        api_.environmentDestroy();
        environmentInitialized_ = false;
    }
    if (api_.signalsLeave()) return fail("signals-leave", errno);
    entered_ = false;
    if (!restoreOwnerContext()) return false;
    if (api_.signalsFinish()) return fail("signals-finish", errno);
    if (rpgmr_signal_broker_finish(token_)) return fail("broker-finish", errno);
    token_ = 0;
    if (streamsTransferred_ && api_.stdioDestroy()) return fail("stdio-destroy", errno);
    if (dynamicInitialized_) {
        if (api_.dynamicDestroy()) return fail("dynamic-destroy", errno);
        dynamicInitialized_ = false;
    }
    state_ = State::retired;
    stage_ = "retired";
    return true;
}

bool RPGMRPrivateRuntime::verifyCleanupBoundary() {
    if (state_ != State::ready) return fail("cleanup-state", EINVAL);
    if (!pthread_equal(owner_, pthread_self())) return fail("cleanup-owner", EPERM);
    if (!entered_ || !rpgmr_signal_broker_current(token_) ||
        rpgmr_signal_broker_lease_count(token_) != 1 || api_.pendingWorkers())
        return fail("worker-quiescence", EBUSY);
    if (!api_.cleanupComplete()) return fail("ruby-cleanup-incomplete", EBUSY);
    return true;
}

bool RPGMRPrivateRuntime::retireAfterCleanup() {
    if (state_ != State::ready) return fail("retire-state", EINVAL);
    return retire(true);
}
