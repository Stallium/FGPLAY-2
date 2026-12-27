#ifndef RPGMR_DIRECT_POINTER_INGRESS_H
#define RPGMR_DIRECT_POINTER_INGRESS_H

#include <atomic>
#include <cstdint>
#include <mutex>
#include <utility>

/*
 * Serializes host pointer publication with every cancellation/teardown
 * boundary. The publisher callback deliberately runs while the gate mutex is
 * held: close() cannot return while allocation or SDL_PushEvent is still in
 * flight, and invalidate() gives queued payloads a strictly older generation.
 *
 * Consumers do not take the mutex. They compare the payload generation with
 * generation(), whose acquire load observes the release sequence published by
 * invalidate()/close().
 */
class DirectPointerIngressGate
{
public:
    DirectPointerIngressGate()
        : generation_(1),
          ready_(false)
    {
    }

    void open()
    {
        std::lock_guard<std::mutex> lock(mutex_);
        ready_.store(true, std::memory_order_release);
    }

    template <typename Publisher>
    bool publish(Publisher &&publisher)
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (!ready_.load(std::memory_order_acquire))
            return false;
        const uint64_t generation =
            generation_.load(std::memory_order_acquire);
        return std::forward<Publisher>(publisher)(generation);
    }

    template <typename Mutation>
    uint64_t invalidate(Mutation &&mutation)
    {
        std::lock_guard<std::mutex> lock(mutex_);
        const uint64_t generation =
            generation_.fetch_add(1, std::memory_order_acq_rel) + 1;
        std::forward<Mutation>(mutation)();
        return generation;
    }

    /*
     * Reopens a boundary only if no publisher invalidation, lifecycle close or
     * newer surface ACK has crossed it in the meantime. This is the restore
     * half of a failed surface-mutation transaction; accepting an old restore
     * after any intervening close could resurrect stale coordinates.
     */
    template <typename Mutation>
    bool invalidateIfGeneration(
        uint64_t expectedGeneration,
        Mutation &&mutation)
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (generation_.load(std::memory_order_acquire) !=
            expectedGeneration) {
            return false;
        }
        generation_.fetch_add(1, std::memory_order_acq_rel);
        std::forward<Mutation>(mutation)();
        return true;
    }

    template <typename Mutation>
    void close(Mutation &&mutation)
    {
        std::lock_guard<std::mutex> lock(mutex_);
        ready_.store(false, std::memory_order_release);
        generation_.fetch_add(1, std::memory_order_acq_rel);
        std::forward<Mutation>(mutation)();
    }

    uint64_t generation() const
    {
        return generation_.load(std::memory_order_acquire);
    }

    bool ready() const
    {
        return ready_.load(std::memory_order_acquire);
    }

private:
    mutable std::mutex mutex_;
    std::atomic<uint64_t> generation_;
    std::atomic<bool> ready_;
};

#endif
