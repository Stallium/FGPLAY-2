#ifndef RPGMR_BRIDGE_CALLBACK_H
#define RPGMR_BRIDGE_CALLBACK_H

#include <memory>
#include <mutex>
#include <unordered_map>
#include <utility>

// A host context remains alive until both its registration and every callback
// snapshot have gone away. Retirement never waits for a callback, so the host
// can retire from a callback or its UI task without a cross-thread deadlock.
class BridgeCallbackContexts {
public:
    using Release = void (*)(void *);
    struct Owner {
        void *value;
        Release release;
        Owner(void *value, Release release) : value(value), release(release) {}
        ~Owner() { release(value); }
    };
    using Lease = std::shared_ptr<const Owner>;

    // Takes exactly one owned reference on success; takes none on failure.
    bool adopt(void *value, Release release) {
        if (!value || !release) return false;
        std::lock_guard<std::mutex> lock(mutex);
        if (owners.count(value)) return false;
        owners.emplace(value, std::make_shared<const Owner>(value, release));
        return true;
    }

    Lease find(void *value) {
        std::lock_guard<std::mutex> lock(mutex);
        auto it = owners.find(value);
        return it == owners.end() ? Lease{} : it->second;
    }

    void retire(void *value) {
        Lease retired;
        {
            std::lock_guard<std::mutex> lock(mutex);
            auto it = owners.find(value);
            if (it == owners.end()) return;
            retired = std::move(it->second);
            owners.erase(it);
        }
        // Release outside our lock: destruction may reenter the host bridge.
    }

private:
    std::mutex mutex;
    std::unordered_map<void *, Lease> owners;
};

template <typename Fn>
struct BridgeCallback {
    struct Slot {
        Fn fn;
        void *userdata;
        BridgeCallbackContexts::Lease owner;
    };

    explicit BridgeCallback(BridgeCallbackContexts &contexts) : contexts(contexts) {}

    void set(Fn fn, void *userdata) {
        std::shared_ptr<const Slot> next;
        if (fn) next = std::make_shared<const Slot>(Slot{fn, userdata, contexts.find(userdata)});
        {
            std::lock_guard<std::mutex> lock(slotMutex);
            slot.swap(next);
        }
        // The previous snapshot is released after unlocking, for reentrancy.
    }

    std::shared_ptr<const Slot> snapshot() {
        std::lock_guard<std::mutex> lock(slotMutex);
        return slot;
    }

    template <typename... Args>
    void fire(Args&&... args) {
        auto current = snapshot();
        if (current && current->fn)
            current->fn(std::forward<Args>(args)..., current->userdata);
    }

    void clear() { set(nullptr, nullptr); }
    bool isSet() { auto current = snapshot(); return current && current->fn; }

private:
    BridgeCallbackContexts &contexts;
    std::shared_ptr<const Slot> slot;
    std::mutex slotMutex;
};

#endif
