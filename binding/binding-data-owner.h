#ifndef RPGMR_BINDING_DATA_OWNER_H
#define RPGMR_BINDING_DATA_OWNER_H

#include "binding-util.h"
#include "sharedstate.h"
#include <exception>

// Used by the private-VM entry point. Its lifetime encloses rb_protect and
// ruby_cleanup; no Ruby operation may interrupt construction or destruction.
// Incomplete cleanup deliberately retains the published heap object for the
// quarantined VM. It must never leave registered addresses on a vanished stack.
class RPGMRBindingDataOwner {
public:
    explicit RPGMRBindingDataOwner(int (*cleanupComplete)())
        : data_(new RbData), host_(SharedState::instance),
          cleanupComplete_(cleanupComplete) {
        host_->setBindingData(data_);
    }

    ~RPGMRBindingDataOwner() {
        if (!cleanupComplete_())
            return;
        // The VM's authoritative cleanup gate must exclude any subsequent GC
        // or Ruby worker access. Do not call unregister after VM destruction;
        // legacy MRI also need not have freed its global-root list yet.
        if (SharedState::instance == host_ && host_->bindingData() == data_)
            host_->setBindingData(nullptr);
        delete data_;
    }

    int initializeProtected(void (*initializeBindings)()) {
        Initialization context{data_, initializeBindings, std::exception_ptr()};
        int state = 0;
        rb_protect(initialize, reinterpret_cast<VALUE>(&context), &state);
        // C++ exceptions must not cross MRI's protected frame. Propagate them
        // only once MRI has restored its tag stack; the owner remains pinned
        // unless the VM itself confirms that cleanup completed.
        if (context.nativeFailure)
            std::rethrow_exception(context.nativeFailure);
        return state;
    }

    RPGMRBindingDataOwner(const RPGMRBindingDataOwner &) = delete;
    RPGMRBindingDataOwner &operator=(const RPGMRBindingDataOwner &) = delete;

private:
    struct Initialization {
        RbData *data;
        void (*initializeBindings)();
        std::exception_ptr nativeFailure;
    };

    static VALUE initialize(VALUE opaque) {
        Initialization *context = reinterpret_cast<Initialization *>(opaque);
        try {
            // Every slot starts at Qnil. If registration raises partway
            // through, the completed owner still holds every published
            // address until VM cleanup or quarantine. No unregistration is
            // needed or attempted against an incompletely initialized VM.
            for (VALUE &value : context->data->exc)
                rb_gc_register_address(&value);
            rb_gc_register_address(&context->data->buttoncodeHash);
            context->initializeBindings();
        } catch (...) {
            context->nativeFailure = std::current_exception();
        }
        return Qnil;
    }

    RbData *data_;
    SharedState *host_;
    int (*cleanupComplete_)();
};

#endif
